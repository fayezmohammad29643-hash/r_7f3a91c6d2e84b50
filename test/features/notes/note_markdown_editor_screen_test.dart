import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_autosave_coordinator.dart';

import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/editor/host/fake_note_editor_host.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/models/note_revision.dart';
import 'package:observant/features/notes/services/note_log_service.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';
import 'package:observant/features/notes/screens/note_page_editor_screen.dart';

class _FailingInitializeNoteEditorHost extends FakeNoteEditorHost {
  @override
  Future<void> initialize() async {
    throw StateError('local_asset_manifest_invalid');
  }
}

class _DelayedSurfaceNoteEditorHost extends FakeNoteEditorHost {
  final initializationStarted = Completer<void>();
  final finishInitialization = Completer<void>();
  int surfaceBuilds = 0;

  @override
  Future<void> initialize() async {
    await super.initialize();
    if (!initializationStarted.isCompleted) initializationStarted.complete();
    await finishInitialization.future;
  }

  @override
  Widget buildSurface() {
    surfaceBuilds++;
    return super.buildSurface();
  }
}

class _SurfaceLifecycleProbe extends StatefulWidget {
  const _SurfaceLifecycleProbe({
    required this.onMount,
    required this.onDispose,
    required this.child,
  });

  final VoidCallback onMount;
  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_SurfaceLifecycleProbe> createState() => _SurfaceLifecycleProbeState();
}

class _SurfaceLifecycleProbeState extends State<_SurfaceLifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StableSurfaceNoteEditorHost extends _DelayedSurfaceNoteEditorHost {
  int surfaceMounts = 0;
  int surfaceDisposals = 0;

  @override
  Widget buildSurface() {
    surfaceBuilds++;
    return _SurfaceLifecycleProbe(
      onMount: () => surfaceMounts++,
      onDispose: () => surfaceDisposals++,
      child: Center(
        child: Text(
          isReady ? 'Fake editor ready' : 'Fake editor idle',
          key: const ValueKey('fake-note-editor-surface'),
        ),
      ),
    );
  }
}

class _SnapshotGatedNoteEditorHost extends FakeNoteEditorHost {
  final snapshotRequested = Completer<void>();
  final snapshotResult = Completer<NoteEditorSnapshot>();

  @override
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  }) {
    snapshotRequests++;
    if (!snapshotRequested.isCompleted) snapshotRequested.complete();
    return snapshotResult.future.timeout(timeout);
  }
}

class _RevisionRaceNoteEditorHost extends FakeNoteEditorHost {
  bool _injectConcurrentEdit = true;

  @override
  Future<void> replaceDocument({
    required String expectedDocumentId,
    required String expectedSessionId,
    required int expectedRevision,
    required String markdown,
    required int selectionAnchor,
    required int selectionHead,
  }) async {
    if (_injectConcurrentEdit) {
      _injectConcurrentEdit = false;
      emitDocumentChange('Concurrent CodeMirror edit');
    }
    await super.replaceDocument(
      expectedDocumentId: expectedDocumentId,
      expectedSessionId: expectedSessionId,
      expectedRevision: expectedRevision,
      markdown: markdown,
      selectionAnchor: selectionAnchor,
      selectionHead: selectionHead,
    );
  }
}

class _DelayedReplaceNoteEditorHost extends FakeNoteEditorHost {
  final replacementStarted = Completer<void>();
  final allowReplacement = Completer<void>();
  bool _delayNextReplacement = true;

  @override
  Future<void> replaceDocument({
    required String expectedDocumentId,
    required String expectedSessionId,
    required int expectedRevision,
    required String markdown,
    required int selectionAnchor,
    required int selectionHead,
  }) async {
    if (_delayNextReplacement) {
      _delayNextReplacement = false;
      replacementStarted.complete();
      await allowReplacement.future;
    }
    await super.replaceDocument(
      expectedDocumentId: expectedDocumentId,
      expectedSessionId: expectedSessionId,
      expectedRevision: expectedRevision,
      markdown: markdown,
      selectionAnchor: selectionAnchor,
      selectionHead: selectionHead,
    );
  }
}

/// Runs one fixture I/O operation outside the widget test's FakeAsync zone.
///
/// Call sites await operations sequentially. The autosave path is observed by
/// pumping until its completion signal is set before any SQLite readback starts.
/// Do not queue runAsync calls or attach Future.then callbacks here: those
/// continuations can be captured by FakeAsync and prevent the real I/O result
/// from reaching the widget test.
class _WidgetTestAsyncRunner {
  _WidgetTestAsyncRunner(this._tester);

  final WidgetTester _tester;
  bool _running = false;
  Future<dynamic>? _activeOperation;
  Completer<void>? _activeOperationCompleted;

  Future<T?> run<T>(String label, Future<T> Function() operation) {
    if (_running) {
      throw StateError('Overlapping WidgetTester.runAsync operation: $label');
    }
    _running = true;
    debugPrint('Widget-test real async I/O started: $label');
    final completed = Completer<void>();
    try {
      // Return runAsync directly. Reset the guard inside its real async zone;
      // never wrap its Future in a FakeAsync-zone queue/then chain.
      final active = _tester.runAsync(() async {
        try {
          return await operation();
        } finally {
          _running = false;
          debugPrint('Widget-test real async I/O finished: $label');
        }
      });
      // Keep the exact Future so the test body can join background autosave
      // I/O without starting a second, nested WidgetTester.runAsync callback.
      _activeOperation = active;
      _activeOperationCompleted = completed;
      // Observe the outer runAsync Future from the root zone. Registering this
      // continuation in FakeAsync can strand completion after the callback has
      // finished, especially when cleanup is the final test operation.
      Zone.root.run<void>(() {
        active.then<void>(
          (_) {
            if (!completed.isCompleted) completed.complete();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!completed.isCompleted) completed.complete();
          },
        );
      });
      return active;
    } catch (_) {
      _running = false;
      if (!completed.isCompleted) completed.complete();
      rethrow;
    }
  }

  /// Joins the current real-I/O callback, including autosaves started by the
  /// widget from a lifecycle event. Pump frames while waiting for the outer
  /// runAsync Future so its completion is delivered back into the FakeAsync
  /// test zone even when this is the final I/O operation before the test exits.
  Future<void> waitForActiveOperation() async {
    final active = _activeOperation;
    final completed = _activeOperationCompleted;
    if (active == null || completed == null) return;
    while (!completed.isCompleted) {
      await _tester.pump(const Duration(milliseconds: 1));
    }
    await active;
  }
}

/// Keeps widget-lifecycle reads deterministic while sending actual Markdown
/// writes through the same SQLite Repository implementation used in production.
/// The fixture DB is prepared before mounting; the screen starts from that
/// accepted page, and the save override runs its real transaction outside
/// WidgetTest's FakeAsync zone.
class _WidgetTestSqliteNotesRepository extends NotesRepository {
  _WidgetTestSqliteNotesRepository({
    required _WidgetTestAsyncRunner asyncRunner,
    required Database database,
    required NoteAutosaveJournalStore autosaveJournalStore,
    required NoteFileStore noteFileStore,
    required NotePage initialPage,
  }) : _asyncRunner = asyncRunner,
       _cachedPage = initialPage,
       super(
         database: database,
         autosaveJournalStore: autosaveJournalStore,
         noteFileStore: noteFileStore,
       );

  final _WidgetTestAsyncRunner _asyncRunner;
  NotePage _cachedPage;
  final saveStarted = Completer<void>();
  final firstSavedPage = Completer<NotePage>();
  int saveCalls = 0;

  NotePage get cachedPage => _cachedPage;

  void updateCachedPage(NotePage page) {
    if (page.id != _cachedPage.id) {
      throw ArgumentError.value(page.id, 'page.id', 'Unexpected fixture page.');
    }
    _cachedPage = page;
  }

  @override
  Future<void> initialize() async {
    // The real SQLite Repository initialized this shared Database before the
    // widget was mounted. Avoid starting another FFI operation in FakeAsync.
  }

  @override
  Future<NotePage?> getPageById(String pageId) async =>
      pageId == _cachedPage.id ? _cachedPage : null;

  @override
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) async {
    saveCalls++;
    if (!saveStarted.isCompleted) saveStarted.complete();
    late final NotePage saved;
    await _asyncRunner.run('sqlite-save', () async {
      saved = await super.saveMarkdownContent(
        pageId: pageId,
        contentMd: contentMd,
        expectedContentVersion: expectedContentVersion,
        attachments: attachments,
      );
    });
    _cachedPage = saved;
    if (!firstSavedPage.isCompleted) firstSavedPage.complete(saved);
    return saved;
  }
}

void main() {
  late Directory noteLogTestDirectory;

  setUpAll(() async {
    sqfliteFfiInit();
    // NoteLogService is a process-wide singleton used by later tests in this
    // file. Keep its support directory alive until tearDownAll.
    noteLogTestDirectory = await Directory.systemTemp.createTemp(
      'observant-note-log-widget-tests-',
    );
  });

  tearDownAll(() async {
    await NoteLogService.instance.flush();
    NoteLogService.instance.dispose();
    if (await noteLogTestDirectory.exists()) {
      await noteLogTestDirectory.delete(recursive: true);
    }
  });

  group('NoteMarkdownEditorScreen', () {
    late _MemoryNotesRepository repository;
    late NoteCategory category;

    setUp(() {
      repository = _MemoryNotesRepository();
      repository.failMarkdownSave = false;
      category = NoteCategory(
        id: NoteCategory.defaultJournalId,
        name: NoteCategory.defaultJournalName,
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
    });

    Future<void> openEditor(
      WidgetTester tester, {
      NotePage? page,
      NoteMarkdownImagePicker? pickImage,
      NoteMarkdownFilePicker? pickFile,
      NoteMarkdownImageStore? storeImage,
      NoteMarkdownPlatformFileStore? storePlatformFile,
      NoteFileStore? fileStore,
      NoteEditorHost? editorHost,
      NoteEditorHost Function()? editorHostFactory,
      String? initialAnchorId,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NoteMarkdownEditorScreen(
            category: category,
            page: page,
            repository: repository,
            fileStore: fileStore,
            pickImage: pickImage,
            pickFile: pickFile,
            storeImage: storeImage,
            storePlatformFile: storePlatformFile,
            editorHost: editorHost,
            editorHostFactory: editorHostFactory,
            initialAnchorId: initialAnchorId,
          ),
        ),
      );
      final hasHost = editorHost != null || editorHostFactory != null;
      final editorFinder = !hasHost
          ? find.byKey(const ValueKey<String>('note-markdown-content-field'))
          : find.text('Fake editor ready');
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (editorFinder.evaluate().isNotEmpty) return;
      }
      fail('Markdown editor did not finish loading.');
    }

    testWidgets(
      'persists accepted Callout Markdown through NotesRepository and reopens the exact SQLite source',
      (tester) async {
        final asyncRunner = _WidgetTestAsyncRunner(tester);
        Directory? temporaryDirectory;
        Database? database;
        FakeNoteEditorHost? host;
        var screenMounted = false;
        late final NotesRepository sqliteRepository;
        late final NotePage page;
        late final NoteAutosaveJournalStore autosaveJournalStore;
        late final NoteFileStore noteFileStore;
        late final bool searchIndexReady;
        const pathProviderChannel = MethodChannel(
          'plugins.flutter.io/path_provider',
        );

        try {
          // File-system and SQLite FFI fixture creation must run outside the
          // widget test's FakeAsync zone.
          await asyncRunner.run('sqlite-fixture', () async {
            final tempDirectory = await Directory.systemTemp.createTemp(
              'observant-callout-round-trip-',
            );
            temporaryDirectory = tempDirectory;
            final documentsDirectory = Directory(
              '${tempDirectory.path}/documents',
            );
            await documentsDirectory.create(recursive: true);

            final openedDatabase = await databaseFactoryFfi.openDatabase(
              '${tempDirectory.path}/notes.db',
            );
            database = openedDatabase;
            await openedDatabase.execute('PRAGMA foreign_keys = ON');
            await NotesSchema.create(openedDatabase);
            searchIndexReady = await NotesSearchIndex.ensure(openedDatabase);

            autosaveJournalStore = NoteAutosaveJournalStore(
              rootDirectoryProvider: () async => tempDirectory,
            );
            noteFileStore = NoteFileStore(
              documentsDirectory: () async => documentsDirectory,
            );
            sqliteRepository = NotesRepository(
              database: openedDatabase,
              autosaveJournalStore: autosaveJournalStore,
              noteFileStore: noteFileStore,
            );
            await sqliteRepository.initialize();
            page = await sqliteRepository.createPage(
              categoryId: category.id,
              title: 'Callout persistence',
              contentMd: 'Initial source',
            );
          });
          expect(searchIndexReady, isTrue);

          // NoteLogService persists through path_provider. Widget tests do not
          // register the platform plugin by default; point its support directory
          // at this fixture so diagnostics initialization succeeds instead of
          // leaving a delayed persistence-retry Timer in FakeAsync.
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathProviderChannel, (call) async {
                if (call.method == 'getApplicationSupportDirectory') {
                  return noteLogTestDirectory.path;
                }
                throw MissingPluginException(
                  'Unsupported path_provider method: ${call.method}',
                );
              });

          // Initialize diagnostics while still inside the real async zone. All
          // later screen logs are then buffered in memory until the explicit
          // async flush in finally; no path_provider/file I/O starts in FakeAsync.
          await asyncRunner.run(
            'note-log-initialize',
            () => NoteLogService.instance.initialize(),
          );

          // The screen receives the prepared page through a test-only cache;
          // its autosave still invokes the real NotesRepository SQLite write.
          final screenRepository = _WidgetTestSqliteNotesRepository(
            asyncRunner: asyncRunner,
            database: database!,
            autosaveJournalStore: autosaveJournalStore,
            noteFileStore: noteFileStore,
            initialPage: page,
          );
          host = FakeNoteEditorHost();
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(useMaterial3: true),
              home: NoteMarkdownEditorScreen(
                category: category,
                page: page,
                repository: screenRepository,
                editorHost: host,
              ),
            ),
          );
          screenMounted = true;
          for (var attempt = 0; attempt < 12; attempt++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (host.isReady) break;
          }
          expect(host.isReady, isTrue);
          expect(find.text('Fake editor ready'), findsOneWidget);

          const calloutMarkdown =
              '> [!WARNING]- مراجعة محفوظة 🙂\n'
              '> نص الجسم **عربي**\n'
              '> سطر ثان\n';
          host.emitDocumentChange(calloutMarkdown);

          // Exercise the same final-flush boundary used when Android backgrounds
          // the app. This cancels debounce uncertainty and requires the accepted
          // Host snapshot to finish its real SQLite write before assertions.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          for (var attempt = 0; attempt < 12; attempt++) {
            if (screenRepository.saveStarted.isCompleted) break;
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(screenRepository.saveStarted.isCompleted, isTrue);
          // Autosave starts SQLite I/O from the widget's lifecycle callback.
          // Join that exact active runAsync Future; pumping a fixed number of
          // frames can race a slower SQLite/index transaction, while starting
          // another runAsync callback would overlap the active operation.
          await asyncRunner.waitForActiveOperation();
          expect(screenRepository.firstSavedPage.isCompleted, isTrue);
          final savedPage = await screenRepository.firstSavedPage.future;
          expect(savedPage.contentMd, calloutMarkdown);
          expect(screenRepository.saveCalls, 1);
          expect(screenRepository.cachedPage.contentMd, calloutMarkdown);
          expect(
            screenRepository.cachedPage.contentVersion,
            page.contentVersion + 1,
          );
          // Restore the framework's legal lifecycle transition sequence:
          // paused -> hidden -> inactive -> resumed.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();

          late final NotePage persisted;
          await asyncRunner.run('sqlite-readback', () async {
            final row = await sqliteRepository.getPageById(page.id);
            if (row == null)
              throw StateError('Callout SQLite row disappeared.');
            persisted = row;
          });
          expect(persisted.contentMd, calloutMarkdown);
          expect(persisted.contentVersion, page.contentVersion + 1);

          await tester.pumpWidget(const SizedBox.shrink());
          screenMounted = false;
          await tester.pump();
          final firstHost = host;
          // This test asserts persistence and exact reopen, not the screen's
          // fire-and-forget Host retirement scheduling. Explicitly close the
          // injected Fake Host before creating the next screen session.
          await asyncRunner.run(
            'first-host-dispose',
            () => firstHost.dispose(),
          );

          late final NotePage reopened;
          await asyncRunner.run('sqlite-reopen-readback', () async {
            final row = await sqliteRepository.getPageById(page.id);
            if (row == null)
              throw StateError('Callout SQLite row disappeared on reopen.');
            reopened = row;
          });
          expect(reopened.contentMd, calloutMarkdown);
          expect(reopened.contentVersion, persisted.contentVersion);
          screenRepository.updateCachedPage(reopened);

          // Re-open the exact SQLite row through a fresh screen and Host session.
          host = FakeNoteEditorHost();
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(useMaterial3: true),
              home: NoteMarkdownEditorScreen(
                category: category,
                page: reopened,
                repository: screenRepository,
                editorHost: host,
              ),
            ),
          );
          screenMounted = true;
          for (var attempt = 0; attempt < 12; attempt++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (host.isReady) break;
          }
          expect(host.isReady, isTrue);
          expect(host.acceptedSnapshot?.document, calloutMarkdown);
        } finally {
          if (screenMounted) {
            await tester.pumpWidget(const SizedBox.shrink());
            screenMounted = false;
            await tester.pump();
          }
          // Unmount starts asynchronous Host retirement and may complete a
          // final lifecycle/autosave I/O callback. Join that exact operation
          // before starting explicit Host disposal or fixture teardown.
          await asyncRunner.waitForActiveOperation();
          // The screen starts Host retirement asynchronously. This round-trip
          // test owns cleanup of the injected Fake Host after unmounting so the
          // persistence assertion does not depend on native/WebView retirement.
          final activeHost = host;
          if (activeHost != null) {
            await asyncRunner.run(
              'final-host-dispose',
              () => activeHost.dispose(),
            );
          }

          // Drain diagnostics while its test support-directory channel is
          // still available. This also cancels the normal persistence timer.
          await asyncRunner.run(
            'note-log-flush',
            () => NoteLogService.instance.flush(),
          );
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathProviderChannel, null);

          // Closing SQLite and deleting the fixture directory are also real
          // asynchronous I/O and must not be awaited inside FakeAsync.
          final cleanupOperation = asyncRunner.run(
            'sqlite-fixture-cleanup',
            () async {
              final openedDatabase = database;
              if (openedDatabase?.isOpen == true) {
                await openedDatabase!.close();
              }
              final tempDirectory = temporaryDirectory;
              if (tempDirectory != null && await tempDirectory.exists()) {
                await tempDirectory.delete(recursive: true);
              }
            },
          );
          await asyncRunner.waitForActiveOperation();
          await cleanupOperation;
        }
      },
    );

    testWidgets(
      'mounts the host surface before initialization can load the WebView page',
      (tester) async {
        final host = _StableSurfaceNoteEditorHost();

        await tester.pumpWidget(
          MaterialApp(
            home: NoteMarkdownEditorScreen(
              category: category,
              repository: repository,
              editorHost: host,
            ),
          ),
        );
        await tester.pump();
        await host.initializationStarted.future;
        await tester.pump();

        expect(host.surfaceBuilds, greaterThan(0));
        expect(host.surfaceMounts, 1);
        expect(host.surfaceDisposals, 0);
        expect(
          find.byKey(const ValueKey('fake-note-editor-surface')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        host.finishInitialization.complete();
        await tester.pumpAndSettle();

        expect(find.text('Fake editor ready'), findsOneWidget);
        // Becoming ready must remove only the overlay; it must not replace the
        // Android PlatformView or leave the driver talking to a retired view.
        expect(host.surfaceMounts, 1);
        expect(host.surfaceDisposals, 0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(host.surfaceDisposals, 1);
      },
    );

    testWidgets(
      'uses the host abstraction, mirrors editor changes, and flushes a final snapshot',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-host-integration-page',
          categoryId: category.id,
          title: 'Host integration',
          contentMd: 'Initial source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);

        expect(
          find.byKey(const ValueKey('fake-note-editor-surface')),
          findsOneWidget,
        );
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );
        expect(host.activeDocumentId, page.id);
        expect(host.activeSessionId, isNotEmpty);

        const updatedSource = '# Updated by CodeMirror\n\nمرحبا 🙂';
        host.emitDocumentChange(updatedSource);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == updatedSource) break;
        }

        expect(repository.page?.contentMd, updatedSource);

        host.emitSelectionChange(2, 9, hasFocus: true);
        await tester.tap(find.byTooltip('Bold'));
        await tester.pump();
        await tester.pump();
        expect(host.replaceDocumentRequests, 0);
        expect(host.toolbarCommands, [NoteEditorToolbarCommand.bold]);
        const toolbarSource = '# **Updated** by CodeMirror\n\nمرحبا 🙂';
        final toolbarSnapshot = await host.requestSnapshot();
        expect(toolbarSnapshot.document, toolbarSource);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == toolbarSource) break;
        }
        expect(repository.page?.contentMd, toolbarSource);

        const finalSnapshot = '# Final snapshot before pause';
        host.setDocumentWithoutEvent(finalSnapshot);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == finalSnapshot) break;
        }

        expect(host.snapshotRequests, greaterThan(0));
        expect(repository.page?.contentMd, finalSnapshot);
      },
    );

    testWidgets(
      'keeps the route open until the final Host snapshot is confirmed and committed',
      (tester) async {
        final now = DateTime.utc(2026, 12, 24);
        final page = NotePage(
          id: 'markdown-p07-flush-fence-page',
          categoryId: category.id,
          title: 'P07 flush fence',
          contentMd: 'Previously committed source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = _SnapshotGatedNoteEditorHost();
        await openEditor(tester, page: page, editorHost: host);

        const latestSource = '# Latest source behind the snapshot fence';
        host.emitDocumentChange(latestSource);
        await tester.pump();

        await tester.tap(find.byTooltip('Back'));
        await tester.pump();
        await host.snapshotRequested.future;

        // A route close must not pass the outstanding authoritative snapshot.
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(repository.page!.contentMd, 'Previously committed source');

        host.snapshotResult.complete(
          NoteEditorSnapshot(
            documentId: page.id,
            sessionId: host.activeSessionId!,
            revision: 1,
            document: latestSource,
          ),
        );
        await tester.pumpAndSettle();

        expect(repository.page!.contentMd, latestSource);
        expect(find.text('Fake editor ready'), findsNothing);
      },
    );

    testWidgets(
      'warns when a recovered Host can only restore its last synchronized version',
      (tester) async {
        final host = FakeNoteEditorHost();
        await openEditor(tester, editorHost: host);

        host.simulateRecoveryStart();
        await tester.pump();
        host.simulateRecoveryComplete();
        await tester.pump();
        await tester.pump();

        expect(
          find.text(
            'The last synchronized version was restored. More recent edits that had not reached the app before the interruption may be missing.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'creates a new host-backed note and blurs an active IME before exit',
      (tester) async {
        final host = FakeNoteEditorHost();
        await openEditor(tester, editorHost: host);

        const markdown = '# Newly created\n\nمرحبا Observant 🙂';
        host.emitDocumentChange(markdown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == markdown) break;
        }

        // The first non-empty Host snapshot is supplied directly to
        // createPage, so the canonical row already contains the Markdown.
        expect(repository.page, isNotNull);
        expect(repository.page!.contentMd, markdown);
        expect(repository.savedBodies, isEmpty);

        // Simulate an Android IME that still reports an active pre-edit range
        // when the AppBar back button is pressed.
        host.setCompositionActiveForTesting(true);
        await tester.tap(find.byTooltip('Back'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        expect(host.commands, contains(NoteEditorCommand.blur));
        expect(host.isComposing, isFalse);
        expect(host.snapshotRequests, greaterThan(0));
        expect(repository.page!.contentMd, markdown);
        expect(find.text('Save failed'), findsNothing);
      },
    );

    testWidgets(
      'selects one host through the injected factory without mounting a body TextField',
      (tester) async {
        final host = FakeNoteEditorHost();
        var factoryCalls = 0;

        await openEditor(
          tester,
          editorHostFactory: () {
            factoryCalls++;
            return host;
          },
        );

        expect(factoryCalls, 1);
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'falls back to TextField after host startup failure without opening a second editor',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-host-startup-fallback-page',
          categoryId: category.id,
          title: 'Startup fallback',
          contentMd: 'Persisted startup source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = _FailingInitializeNoteEditorHost();

        await tester.pumpWidget(
          MaterialApp(
            home: NoteMarkdownEditorScreen(
              category: category,
              page: page,
              repository: repository,
              editorHost: host,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('local_asset_manifest_invalid'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('note-editor-textfield-fallback')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('note-editor-textfield-fallback')),
        );
        await tester.pumpAndSettle();

        final bodyFieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        expect(
          bodyFieldFinder,
          findsOneWidget,
          reason:
              'Startup fallback did not activate TextField. Visible text: '
              '${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '').toList()}',
        );
        final field = tester.widget<TextField>(bodyFieldFinder);
        expect(field.controller!.text, 'Persisted startup source');
        expect(find.text('Fake editor ready'), findsNothing);
      },
    );

    testWidgets(
      'requires confirmation and preserves the latest Flutter-accepted mirror on runtime fallback',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-host-runtime-fallback-page',
          categoryId: category.id,
          title: 'Runtime fallback',
          contentMd: 'Persisted version',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        const latestMarkdown = '# Latest accepted mirror\n\nمرحبا 🙂';
        host.emitDocumentChange(latestMarkdown);
        await tester.pump();

        host.simulatePageFailure('main_frame_failed');
        await tester.pump();

        expect(
          find.byKey(const ValueKey('note-editor-textfield-fallback')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('note-editor-textfield-fallback')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('note-editor-fallback-confirm')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('note-editor-fallback-confirm')),
        );
        await tester.pumpAndSettle();

        final bodyFieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        expect(
          bodyFieldFinder,
          findsOneWidget,
          reason:
              'Runtime fallback did not activate TextField. Visible text: '
              '${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '').toList()}',
        );
        final field = tester.widget<TextField>(bodyFieldFinder);
        expect(field.controller!.text, latestMarkdown);
        expect(repository.page!.contentMd, latestMarkdown);
        expect(find.text('Fake editor ready'), findsNothing);
      },
    );

    testWidgets(
      'host retry restores the latest in-memory Markdown, not the older database copy',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-host-retry-page',
          categoryId: category.id,
          title: 'Retry recovery',
          contentMd: 'Persisted version',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);

        const latestMarkdown = 'Latest accepted but not yet persisted';
        host.emitDocumentChange(latestMarkdown);
        host.simulatePageFailure('main_frame_failed');
        await tester.pump();

        expect(find.text('Retry'), findsOneWidget);
        expect(repository.page!.contentMd, 'Persisted version');

        await tester.tap(find.text('Retry'));
        await tester.pump();

        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(host.currentMarkdown, latestMarkdown);
        expect(repository.page!.contentMd, 'Persisted version');
      },
    );

    testWidgets('checks the injected host when the app resumes', (
      tester,
    ) async {
      final host = FakeNoteEditorHost();
      await openEditor(tester, editorHost: host);

      expect(host.resumeChecks, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(host.resumeChecks, 1);
    });

    testWidgets(
      'updates WebView theme and typography while the IME resizes only the editor area',
      (tester) async {
        final host = FakeNoteEditorHost();
        var theme = ThemeData.light();
        var locale = const Locale('en');
        var textScale = 1.0;
        var keyboardInset = 0.0;
        late StateSetter updateShell;

        await tester.pumpWidget(
          MaterialApp(
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => StatefulBuilder(
              builder: (context, setState) {
                updateShell = setState;
                final media = MediaQuery.of(context);
                return MediaQuery(
                  data: media.copyWith(
                    textScaler: TextScaler.linear(textScale),
                    viewInsets: EdgeInsets.only(bottom: keyboardInset),
                  ),
                  child: Theme(
                    data: theme,
                    child: Localizations.override(
                      context: context,
                      locale: locale,
                      delegates: const [
                        GlobalMaterialLocalizations.delegate,
                        GlobalWidgetsLocalizations.delegate,
                        GlobalCupertinoLocalizations.delegate,
                      ],
                      child: Directionality(
                        textDirection: locale.languageCode == 'ar'
                            ? TextDirection.rtl
                            : TextDirection.ltr,
                        child: child!,
                      ),
                    ),
                  ),
                );
              },
            ),
            home: NoteMarkdownEditorScreen(
              category: category,
              repository: repository,
              editorHost: host,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Fake editor ready'), findsOneWidget);
        final lightPresentation = host.currentPresentation;
        expect(lightPresentation.brightness, 'light');
        expect(lightPresentation.languageTag, 'en');
        expect(lightPresentation.keyboardVisible, isFalse);
        expect(lightPresentation.viewportHeight, greaterThan(0));

        updateShell(() {
          theme = ThemeData.dark();
          locale = const Locale('ar');
          textScale = 1.5;
          keyboardInset = 280;
        });
        await tester.pumpAndSettle();

        final darkPresentation = host.currentPresentation;
        expect(darkPresentation.brightness, 'dark');
        expect(darkPresentation.languageTag, 'ar');
        expect(darkPresentation.fallbackDirection, 'rtl');
        expect(darkPresentation.fontSize, 24);
        expect(darkPresentation.keyboardVisible, isTrue);
        expect(darkPresentation.keyboardInsetBottom, 280);
        expect(
          darkPresentation.viewportHeight,
          lessThan(lightPresentation.viewportHeight),
        );
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(find.byTooltip('Bold'), findsOneWidget);
        expect(host.activeDocumentId, isNotNull);
        expect(host.presentationUpdates, greaterThan(1));
      },
    );

    testWidgets(
      'find mode stays active and replaces only the selected match on demand',
      (tester) async {
        final now = DateTime.utc(2026, 12, 24);
        final page = NotePage(
          id: 'find-replace-interactive-page',
          categoryId: category.id,
          title: 'Find replace interactive',
          contentMd: 'cat cat cat',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();
        await openEditor(tester, page: page, editorHost: host);

        await tester.tap(find.byTooltip('Find and replace'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(TextField),
              )
              .at(0),
          'cat',
        );
        await tester.enterText(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(TextField),
              )
              .at(1),
          'fox',
        );
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Previous match'), findsOneWidget);
        expect(find.byTooltip('Next match'), findsOneWidget);
        expect(find.byTooltip('Replace selected match'), findsOneWidget);
        expect(find.byTooltip('Exit find mode'), findsOneWidget);
        expect(host.currentSelectionAnchor, 0);
        expect(host.currentSelectionHead, 3);

        await tester.tap(find.byTooltip('Replace selected match'));
        await tester.pumpAndSettle();
        expect(host.currentMarkdown, 'fox cat cat');
        expect(host.currentSelectionAnchor, 4);
        expect(host.currentSelectionHead, 7);

        await tester.tap(find.byTooltip('Next match'));
        await tester.pumpAndSettle();
        expect(host.currentSelectionAnchor, 8);
        expect(host.currentSelectionHead, 11);

        await tester.tap(find.byTooltip('Previous match'));
        await tester.pumpAndSettle();
        expect(host.currentSelectionAnchor, 4);
        expect(host.currentSelectionHead, 7);

        await tester.tap(find.byTooltip('Replace selected match'));
        await tester.pumpAndSettle();
        expect(host.currentMarkdown, 'fox fox cat');
        expect(host.currentSelectionAnchor, 8);
        expect(host.currentSelectionHead, 11);

        await tester.tap(find.byTooltip('Exit find mode'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Exit find mode'), findsNothing);
      },
    );

    testWidgets(
      'restores CodeMirror focus and preserves selection after find dialog',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'p06-focus-dialog-selection-page',
          categoryId: category.id,
          title: 'Focus dialog selection',
          contentMd: '0123456789',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();
        await openEditor(tester, page: page, editorHost: host);
        expect(host.isReady, isTrue);
        host.emitSelectionChange(3, 8, hasFocus: true);

        await tester.tap(find.byTooltip('Find and replace'));
        await tester.pumpAndSettle();
        expect(find.text('Find and replace'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(host.isReady, isTrue);
        expect(host.currentHasFocus, isTrue);
        expect(host.currentSelectionAnchor, 3);
        expect(host.currentSelectionHead, 8);
        expect(host.commands, contains(NoteEditorCommand.focus));
      },
    );

    testWidgets(
      'does not steal focus after a dialog opened while CodeMirror was unfocused',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'p06-unfocused-dialog-selection-page',
          categoryId: category.id,
          title: 'Unfocused dialog selection',
          contentMd: '0123456789',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();
        await openEditor(tester, page: page, editorHost: host);
        expect(host.isReady, isTrue);
        host.emitSelectionChange(2, 6, hasFocus: false);
        final focusCommandsBefore = host.commands
            .where((command) => command == NoteEditorCommand.focus)
            .length;

        await tester.tap(find.byTooltip('Find and replace'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        final focusCommandsAfter = host.commands
            .where((command) => command == NoteEditorCommand.focus)
            .length;
        expect(focusCommandsAfter, focusCommandsBefore);
        expect(host.currentHasFocus, isFalse);
      },
    );

    testWidgets(
      'system back blurs CodeMirror before the note route can close',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'p06-keyboard-back-selection-page',
          categoryId: category.id,
          title: 'Keyboard back selection',
          contentMd: '0123456789',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();
        var keyboardInset = 240.0;
        late StateSetter updateShell;

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => StatefulBuilder(
              builder: (context, setState) {
                updateShell = setState;
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    viewInsets: EdgeInsets.only(bottom: keyboardInset),
                  ),
                  child: child!,
                );
              },
            ),
            home: NoteMarkdownEditorScreen(
              category: category,
              page: page,
              repository: repository,
              editorHost: host,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(host.isReady, isTrue);
        host.emitSelectionChange(1, 4, hasFocus: true);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.byTooltip('Find and replace'), findsOneWidget);
        expect(host.isReady, isTrue);
        expect(host.currentHasFocus, isFalse);
        expect(host.commands, contains(NoteEditorCommand.blur));

        updateShell(() => keyboardInset = 0);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('offers Markdown and bundle transfer actions', (tester) async {
      await openEditor(tester);
      await tester.tap(find.byTooltip('Import and export'));
      await tester.pumpAndSettle();
      expect(find.text('Export Markdown'), findsOneWidget);
      expect(find.text('Export Observant bundle'), findsOneWidget);
      expect(find.text('Import Markdown'), findsOneWidget);
      expect(find.text('Import Observant bundle'), findsOneWidget);
    });

    testWidgets('opens the editor at the requested Markdown anchor', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 10);
      final page = NotePage(
        id: 'markdown-anchor-navigation-page',
        categoryId: category.id,
        title: 'Anchor navigation',
        contentMd: 'First paragraph.\n\nSecond paragraph.\n^target-section',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = page;

      await openEditor(tester, page: page, initialAnchorId: 'target-section');

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      expect(
        field.controller!.selection.baseOffset,
        'First paragraph.\n\nSecond paragraph.\n^target-section'.length,
      );
      expect(repository.savedBodies, isEmpty);
    });

    testWidgets('edits source Markdown and autosaves to the repository', (
      tester,
    ) async {
      await openEditor(tester);
      const markdown = '# Heading\n\nمرحبا **Observant**.';
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        markdown,
      );
      await tester.pump(const Duration(milliseconds: 700));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page?.contentMd == markdown) break;
      }

      expect(repository.page, isNotNull);
      expect(repository.page!.contentMd, markdown);
      expect(repository.page!.contentVersion, 1);
      expect(repository.savedBodies, isEmpty);
    });

    testWidgets(
      'CodeMirror autosave persists the Host accepted mirror, not a controller snapshot',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'host-autosave-page',
          categoryId: category.id,
          title: 'Host autosave',
          contentMd: 'initial source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        const markdown = '# Saved from CodeMirror\n\nالمحتوى المقبول من Host.';
        host.emitDocumentChange(markdown);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == markdown) break;
        }

        expect(repository.page?.contentMd, markdown);
        expect(repository.page?.contentVersion, 2);
        expect(repository.savedBodies, [markdown]);
        expect(host.snapshotRequests, 0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'persists the latest CodeMirror revision after an in-flight save',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'host-in-flight-page',
          categoryId: category.id,
          title: 'Host in-flight save',
          contentMd: 'initial source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.delayNextMarkdownSave = true;
        repository.markdownSaveStarted = Completer<void>();
        repository.releaseMarkdownSave = Completer<void>();
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        host.emitDocumentChange('first accepted source');
        await tester.pump(const Duration(milliseconds: 700));
        await repository.markdownSaveStarted!.future.timeout(
          const Duration(seconds: 2),
        );

        host.emitDocumentChange('latest accepted source');
        await tester.pump();
        repository.releaseMarkdownSave!.complete();

        for (var attempt = 0; attempt < 12; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (repository.page?.contentMd == 'latest accepted source' &&
              repository.savedBodies.length == 2) {
            break;
          }
        }

        expect(repository.savedBodies, [
          'first accepted source',
          'latest accepted source',
        ]);
        expect(repository.savedContentVersions, [2, 3]);
        expect(repository.page?.contentMd, 'latest accepted source');
        expect(repository.page?.contentVersion, 3);
        expect(repository.maximumConcurrentMarkdownSaves, 1);
        expect(host.acceptedSnapshot?.revision, 2);
        expect(host.snapshotRequests, 0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'two editor sources cannot overwrite a newer Repository version',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'two-source-conflict-page',
          categoryId: category.id,
          title: 'Two source conflict',
          contentMd: 'initial source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.delayNextMarkdownSave = true;
        repository.markdownSaveStarted = Completer<void>();
        repository.releaseMarkdownSave = Completer<void>();
        final firstHost = FakeNoteEditorHost();
        final secondHost = FakeNoteEditorHost();

        await tester.pumpWidget(
          MaterialApp(
            home: Column(
              children: [
                Expanded(
                  child: NoteMarkdownEditorScreen(
                    category: category,
                    page: page,
                    repository: repository,
                    editorHost: firstHost,
                  ),
                ),
                Expanded(
                  child: NoteMarkdownEditorScreen(
                    category: category,
                    page: page,
                    repository: repository,
                    editorHost: secondHost,
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(firstHost.currentMarkdown, 'initial source');
        expect(secondHost.currentMarkdown, 'initial source');

        firstHost.emitDocumentChange('committed by source A');
        await tester.pump(const Duration(milliseconds: 700));
        await repository.markdownSaveStarted!.future.timeout(
          const Duration(seconds: 2),
        );

        // Source B has the same original content_version. Its first snapshot
        // queues behind A's in-flight Repository write.
        secondHost.emitDocumentChange('stale snapshot from source B');
        await tester.pump(const Duration(milliseconds: 700));
        secondHost.emitDocumentChange('newest pending generation from B');
        await tester.pump();

        repository.releaseMarkdownSave!.complete();
        for (var attempt = 0; attempt < 16; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (repository.attemptedMarkdownBodies.contains(
            'stale snapshot from source B',
          )) {
            break;
          }
        }

        expect(repository.page?.contentMd, 'committed by source A');
        expect(repository.page?.contentVersion, 2);
        expect(repository.savedBodies, ['committed by source A']);
        expect(repository.attemptedMarkdownBodies, [
          'committed by source A',
          'stale snapshot from source B',
        ]);
        expect(repository.maximumConcurrentMarkdownSaves, 1);

        // B's newer generation arrived while its older snapshot waited for
        // A's write. A lifecycle flush must drain that still-dirty generation;
        // it must conflict again rather than overwrite A's committed source.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        for (var attempt = 0; attempt < 16; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (repository.attemptedMarkdownBodies.contains(
            'newest pending generation from B',
          )) {
            break;
          }
        }

        expect(repository.page?.contentMd, 'committed by source A');
        expect(repository.page?.contentVersion, 2);
        expect(repository.savedBodies, ['committed by source A']);
        expect(
          repository.attemptedMarkdownBodies,
          contains('newest pending generation from B'),
        );
        expect(repository.maximumConcurrentMarkdownSaves, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('Undo and Redo restore source text edits', (tester) async {
      await openEditor(tester);
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(fieldFinder, 'First');
      await tester.pump();
      await tester.enterText(fieldFinder, 'Second');
      await tester.pump();

      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.controller!.text, 'First');

      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(field.controller!.text, 'Second');
    });

    testWidgets('Arabic input resolves the editor direction to RTL', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: MaterialApp(
            home: NoteMarkdownEditorScreen(
              category: category,
              repository: repository,
            ),
          ),
        ),
      );
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (fieldFinder.evaluate().isNotEmpty) break;
      }
      await tester.enterText(fieldFinder, 'مرحبا Observant');
      await tester.pump();
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.textDirection, TextDirection.rtl);
    });

    testWidgets('lifecycle pause flushes the latest Markdown source', (
      tester,
    ) async {
      await openEditor(tester);
      const markdown = 'Saved on lifecycle pause';
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        markdown,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page?.contentMd == markdown) break;
      }
      expect(repository.page?.contentMd, markdown);
    });

    testWidgets(
      'inactive lifecycle changes do not flush a live IME session; background pause blurs before snapshot',
      (tester) async {
        final host = FakeNoteEditorHost();
        await openEditor(tester, editorHost: host);
        host.setCompositionActiveForTesting(true);
        final snapshotsBeforeInactive = host.snapshotRequests;

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(host.snapshotRequests, snapshotsBeforeInactive);
        expect(host.isComposing, isTrue);

        // A transient inactive/resumed pair (for example during keyboard or
        // focus routing) is not a full application background transition.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(host.resumeChecks, 0);
        expect(host.snapshotRequests, snapshotsBeforeInactive);

        // A subsequent real background transition follows Flutter's valid
        // inactive -> hidden -> paused lifecycle sequence.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        expect(host.commands, contains(NoteEditorCommand.blur));
        expect(host.isComposing, isFalse);
        expect(host.snapshotRequests, greaterThan(snapshotsBeforeInactive));

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(host.resumeChecks, 1);
      },
    );

    testWidgets(
      'keeps the CodeMirror surface mounted while preview is visible',
      (tester) async {
        final host = _StableSurfaceNoteEditorHost()
          ..finishInitialization.complete();
        await openEditor(tester, editorHost: host);

        expect(host.surfaceMounts, 1);
        await tester.tap(find.byTooltip('Preview'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('note-markdown-preview')),
          findsOneWidget,
        );
        expect(host.surfaceDisposals, 0);

        await tester.tap(find.byTooltip('Edit'));
        await tester.pumpAndSettle();
        expect(host.surfaceMounts, 1);
        expect(host.surfaceDisposals, 0);
        expect(host.isReady, isTrue);
      },
    );

    testWidgets('does not close when the final Host snapshot is unavailable', (
      tester,
    ) async {
      final host = FakeNoteEditorHost();
      await openEditor(tester, editorHost: host);
      host.setReadyForTesting(false);

      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));

      expect(find.byTooltip('Back'), findsOneWidget);
      expect(
        find.text(
          'The latest changes could not be saved. The note remains open.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('failed save keeps the editor open with its source intact', (
      tester,
    ) async {
      repository.failMarkdownSave = true;
      final now = DateTime.utc(2026, 12, 10);
      final existingPage = NotePage(
        id: 'markdown-save-failure-page',
        categoryId: category.id,
        title: 'Existing note',
        contentMd: '',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = existingPage;
      await openEditor(tester, page: existingPage);
      const markdown = '# Keep this text';
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(fieldFinder, markdown);
      await tester.pump();
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(fieldFinder, findsOneWidget);
      expect(tester.widget<TextField>(fieldFinder).controller!.text, markdown);
      expect(find.text('Save failed'), findsOneWidget);

      // A later successful flush must clear the recoverable error state so
      // PopScope does not continue trapping the user in an already-saved note.
      repository.failMarkdownSave = false;
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(repository.page?.contentMd, markdown);
      expect(find.text('Save failed'), findsNothing);
    });

    testWidgets(
      'surfaces a Repository version conflict and never retries stale local content',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-close-conflict-page',
          categoryId: category.id,
          title: 'Concurrent edit',
          contentMd: 'Original source',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        await openEditor(tester, page: page);

        // Another editor commits after this screen loaded its content_version.
        repository.page = page.copyWith(
          contentMd: 'Newer source committed elsewhere',
          contentVersion: 2,
          updatedAt: now.add(const Duration(seconds: 1)),
        );

        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        const localSource = 'Local source that must be retained';
        await tester.enterText(fieldFinder, localSource);
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pump();

        expect(repository.page!.contentMd, 'Newer source committed elsewhere');
        expect(repository.page!.contentVersion, 2);
        expect(repository.attemptedMarkdownBodies, [localSource]);
        expect(find.text('Version conflict'), findsOneWidget);
        expect(
          tester.widget<TextField>(fieldFinder).controller!.text,
          localSource,
        );

        // Further local edits must not cause automatic retries with the stale
        // expected content_version.
        const editedAgain = 'Updated local conflict copy';
        await tester.enterText(fieldFinder, editedAgain);
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pump();
        expect(repository.attemptedMarkdownBodies, [localSource]);
        expect(repository.page!.contentMd, 'Newer source committed elsewhere');

        await tester.tap(find.byTooltip('Back'));
        await tester.pump();
        expect(fieldFinder, findsOneWidget);
        expect(find.text('Version conflict'), findsOneWidget);
        expect(
          find.textContaining('A newer version was saved elsewhere'),
          findsOneWidget,
        );
        expect(repository.page!.contentMd, 'Newer source committed elsewhere');
      },
    );

    testWidgets(
      'revision history restores Markdown without changing metadata',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-revision-page',
          categoryId: category.id,
          title: 'Revision metadata',
          summary: 'Must remain unchanged',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-revision-2',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Restored Markdown source',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];

        await openEditor(tester, page: page);
        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
        );
        expect(field.controller!.text, '# Restored Markdown source');
        expect(repository.page!.contentMd, '# Restored Markdown source');
        expect(repository.page!.contentVersion, 5);
        expect(repository.page!.title, 'Revision metadata');
        expect(repository.page!.summary, 'Must remain unchanged');
      },
    );

    testWidgets(
      'revision history restores the live CodeMirror source and repository together',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-host-revision-page',
          categoryId: category.id,
          title: 'Host revision metadata',
          summary: 'Must remain unchanged',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-host-revision-2',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Restored Markdown source',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        expect(host.currentMarkdown, '# Restored Markdown source');
        expect(repository.page!.contentMd, '# Restored Markdown source');
        expect(repository.page!.contentVersion, 5);
        expect(repository.page!.title, 'Host revision metadata');
        expect(repository.page!.summary, 'Must remain unchanged');
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'revision restore reloads the latest Repository source after a CAS conflict',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-host-revision-cas-page',
          categoryId: category.id,
          title: 'Concurrent Repository metadata',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-host-revision-cas',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Older selected revision',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();

        // Simulate another editor committing after the user chose a revision
        // but before confirmation. The stale restore must fail closed.
        repository.page = page.copyWith(
          contentMd: 'Newer Repository source from another editor',
          contentVersion: 5,
          updatedAt: now.add(const Duration(seconds: 1)),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        expect(
          repository.page!.contentMd,
          'Newer Repository source from another editor',
        );
        expect(repository.page!.contentVersion, 5);
        expect(
          host.currentMarkdown,
          'Newer Repository source from another editor',
        );
        expect(
          find.textContaining('The note changed elsewhere'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'failed repository revision restore rolls the CodeMirror source back',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-host-rollback-page',
          categoryId: category.id,
          title: 'Rollback metadata',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.failRevisionRestore = true;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-host-rollback-revision',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Must not remain in the editor',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];
        final host = FakeNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        expect(host.currentMarkdown, 'Current Markdown source');
        expect(repository.page!.contentMd, 'Current Markdown source');
        expect(repository.page!.contentVersion, 4);
        expect(
          find.textContaining('simulated_revision_restore_failure'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'stale revision restore preserves and persists a newer CodeMirror edit',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-host-revision-race-page',
          categoryId: category.id,
          title: 'Concurrent edit metadata',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-host-revision-race',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Older selected revision',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];
        final host = _RevisionRaceNoteEditorHost();

        await openEditor(tester, page: page, editorHost: host);
        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        expect(host.currentMarkdown, 'Concurrent CodeMirror edit');
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page!.contentMd == 'Concurrent CodeMirror edit') {
            break;
          }
        }
        expect(repository.page!.contentMd, 'Concurrent CodeMirror edit');
        expect(repository.page!.contentVersion, 5);
      },
    );

    testWidgets(
      'image insertion stores a page-owned attachment and Markdown URI',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-image-page',
          categoryId: category.id,
          title: 'Image note',
          contentMd: '',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        String? storedPageId;
        String? storedFolder;
        String? storedName;

        await openEditor(
          tester,
          page: page,
          pickImage: () async =>
              XFile('/picked/diagram.png', name: 'diagram.png'),
          storeImage:
              ({
                required sourcePath,
                required pageId,
                required folder,
                required originalName,
                required maxBytes,
              }) async {
                storedPageId = pageId;
                storedFolder = folder;
                storedName = originalName;
                return StoredNoteFile(
                  path: '/managed/$pageId/$originalName',
                  sizeBytes: 4,
                  mimeType: 'image/png',
                );
              },
        );

        await tester.tap(find.byTooltip('Insert image'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page!.contentMd.contains('observant-attachment://')) {
            break;
          }
        }

        expect(storedPageId, page.id);
        expect(storedFolder, 'images');
        expect(storedName, 'diagram.png');
        expect(
          repository.page!.contentMd,
          matches(RegExp(r'!\[diagram\.png\]\(observant-attachment://[^)]+\)')),
        );
        expect(repository.savedAttachments, hasLength(1));
        expect(repository.savedAttachments.single.pageId, page.id);
        expect(repository.savedAttachments.single.fileName, 'diagram.png');
      },
    );

    testWidgets('file insertion stores an attachment and Markdown link URI', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 10);
      final page = NotePage(
        id: 'markdown-file-page',
        categoryId: category.id,
        title: 'File note',
        contentMd: '',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = page;
      String? storedPageId;
      String? storedFolder;

      await openEditor(
        tester,
        page: page,
        pickFile: () async => PlatformFile(
          name: 'report.pdf',
          size: 8,
          bytes: Uint8List.fromList([37, 80, 68, 70, 45, 49, 46, 55]),
        ),
        storePlatformFile:
            ({
              required pickedFile,
              required pageId,
              required folder,
              required maxBytes,
            }) async {
              storedPageId = pageId;
              storedFolder = folder;
              return StoredNoteFile(
                path: '/managed/$pageId/${pickedFile.name}',
                sizeBytes: pickedFile.size,
                mimeType: 'application/pdf',
              );
            },
      );

      await tester.tap(find.byTooltip('Attach file'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page!.contentMd.contains('observant-attachment://')) {
          break;
        }
      }

      expect(storedPageId, page.id);
      expect(storedFolder, 'attachments');
      expect(
        repository.page!.contentMd,
        matches(RegExp(r'\[report\.pdf\]\(observant-attachment://[^)]+\)')),
      );
      expect(repository.savedAttachments, hasLength(1));
      expect(repository.savedAttachments.single.mimeType, 'application/pdf');
    });

    testWidgets(
      'Host attachment save waits for the CodeMirror replacement acknowledgement',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-host-attachment-page',
          categoryId: category.id,
          title: 'Host attachment',
          contentMd: '',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        // Real filesystem operations must run outside the widget test's
        // FakeAsync zone. Otherwise createTemp/create/write can leave the
        // test and its Host queue waiting until the global ten-minute timeout.
        final documents = await tester.runAsync(
          () => Directory.systemTemp.createTemp('observant-host-attachment-'),
        );
        expect(documents, isNotNull);
        final tempDocuments = documents!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDocuments.exists()) {
              await tempDocuments.delete(recursive: true);
            }
          });
        });
        final managedFile = File(
          '${tempDocuments.path}/notes/pages/${page.id}/attachments/report.pdf',
        );
        await tester.runAsync(() async {
          await managedFile.create(recursive: true);
          await managedFile.writeAsBytes(const <int>[
            37,
            80,
            68,
            70,
            45,
            49,
            46,
            55,
          ], flush: true);
        });
        final host = _DelayedReplaceNoteEditorHost();
        // Always release the delayed Host operation during teardown, even when
        // an assertion fails before the acknowledgement path is reached.
        addTearDown(() {
          if (!host.allowReplacement.isCompleted) {
            host.allowReplacement.complete();
          }
        });

        await openEditor(
          tester,
          page: page,
          editorHost: host,
          fileStore: NoteFileStore(
            documentsDirectory: () async => tempDocuments,
          ),
          pickFile: () async => PlatformFile(
            name: 'report.pdf',
            size: 8,
            bytes: Uint8List.fromList(const <int>[
              37,
              80,
              68,
              70,
              45,
              49,
              46,
              55,
            ]),
          ),
          storePlatformFile:
              ({
                required pickedFile,
                required pageId,
                required folder,
                required maxBytes,
              }) async => StoredNoteFile(
                path: managedFile.path,
                sizeBytes: pickedFile.size,
                mimeType: 'application/pdf',
              ),
        );

        await tester.tap(find.byTooltip('Attach file'));
        await tester.pump();
        // Fail quickly with a useful assertion instead of leaving an unresolved
        // Future that makes the entire suite wait for the ten-minute test limit.
        for (
          var attempt = 0;
          attempt < 10 && !host.replacementStarted.isCompleted;
          attempt++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          host.replacementStarted.isCompleted,
          isTrue,
          reason: 'A Host-backed attachment must dispatch its Markdown edit.',
        );
        await tester.pump(const Duration(milliseconds: 650));

        // The old mirror is still authoritative until CodeMirror accepts the
        // replacement, so no autosave may prune the pending attachment yet.
        expect(await tester.runAsync(managedFile.exists), isTrue);
        expect(repository.savedAttachments, isEmpty);

        host.allowReplacement.complete();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.savedAttachments.isNotEmpty) break;
        }

        expect(host.currentMarkdown, contains('observant-attachment://'));
        expect(repository.page!.contentMd, contains('observant-attachment://'));
        expect(repository.savedAttachments, hasLength(1));
        expect(await tester.runAsync(managedFile.exists), isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('find and replace edits the Markdown source buffer', (
      tester,
    ) async {
      await openEditor(tester);
      final bodyFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(bodyFinder, 'Alpha beta alpha');
      await tester.tap(find.byTooltip('Find and replace'));
      await tester.pumpAndSettle();

      final findField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Find',
      );
      final replaceField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Replace with',
      );
      await tester.enterText(findField, 'alpha');
      await tester.enterText(replaceField, 'gamma');
      await tester.tap(find.widgetWithText(FilledButton, 'Replace all'));
      await tester.pump();

      expect(
        tester.widget<TextField>(bodyFinder).controller!.text,
        'gamma beta gamma',
      );
    });

    testWidgets('toolbar formats selected source as Markdown', (tester) async {
      await openEditor(tester);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      final controller = field.controller!;
      controller.value = const TextEditingValue(
        text: 'selected',
        selection: TextSelection(baseOffset: 0, extentOffset: 8),
      );
      await tester.tap(find.byTooltip('Bold'));
      await tester.pump();
      expect(controller.text, '**selected**');
    });

    testWidgets('preview is derived from the same Markdown buffer', (
      tester,
    ) async {
      await openEditor(tester);
      const markdown = '# Preview heading\n\n**Bold text**';
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        markdown,
      );
      await tester.tap(find.byTooltip('Preview'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey<String>('note-markdown-preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        findsNothing,
      );
      expect(find.text('Preview heading'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      expect(field.controller!.text, markdown);
    });

    testWidgets(
      'integrates the host through the compatibility route and reopens exact Markdown',
      (tester) async {
        final now = DateTime.utc(2026, 12, 22);
        const originalMarkdown =
            '# Screen integration\r\n\r\nOriginal source مرحبا 🙂';
        const updatedMarkdown = '# Updated screen\r\n\r\n**Markdown** مرحبا 🙂';
        final page = NotePage(
          id: 'markdown-screen-integration-page',
          categoryId: category.id,
          title: 'Screen integration title',
          summary: 'Flutter-owned note summary',
          contentMd: originalMarkdown,
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        final firstHost = FakeNoteEditorHost();

        await tester.pumpWidget(
          MaterialApp(
            home: NotePageEditorScreen(
              category: category,
              page: page,
              repository: repository,
              editorHost: firstHost,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(firstHost.currentMarkdown, originalMarkdown);
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('note-markdown-title-field')),
              )
              .controller!
              .text,
          'Screen integration title',
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(
                  const ValueKey<String>('note-markdown-summary-field'),
                ),
              )
              .controller!
              .text,
          'Flutter-owned note summary',
        );
        expect(find.byTooltip('Bold'), findsOneWidget);

        firstHost.emitDocumentChange(updatedMarkdown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == updatedMarkdown) break;
        }
        expect(repository.page?.contentMd, updatedMarkdown);

        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(firstHost.commands, contains(NoteEditorCommand.undo));
        expect(firstHost.currentMarkdown, originalMarkdown);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == originalMarkdown) break;
        }
        expect(repository.page?.contentMd, originalMarkdown);

        await tester.tap(find.byTooltip('Redo'));
        await tester.pump();
        expect(firstHost.commands, contains(NoteEditorCommand.redo));
        expect(firstHost.currentMarkdown, updatedMarkdown);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == updatedMarkdown) break;
        }
        expect(repository.page?.contentMd, updatedMarkdown);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final reopenedHost = FakeNoteEditorHost();
        await tester.pumpWidget(
          MaterialApp(
            home: NotePageEditorScreen(
              category: category,
              page: page,
              repository: repository,
              editorHost: reopenedHost,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(reopenedHost.currentMarkdown, updatedMarkdown);
        expect(find.text('Fake editor ready'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
          findsNothing,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('note-markdown-title-field')),
              )
              .controller!
              .text,
          'Screen integration title',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('legacy editor route name delegates to Markdown editor', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NotePageEditorScreen(
            category: category,
            repository: repository,
          ),
        ),
      );
      final editorFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (editorFinder.evaluate().isNotEmpty) break;
      }
      expect(editorFinder, findsOneWidget);
      expect(find.byType(NoteMarkdownEditorScreen), findsOneWidget);
    });
  });

  test('continues Markdown list markers on Enter and exits empty items', () {
    const formatter = MarkdownAutoIndentFormatter();
    final listResult = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '- Item',
        selection: TextSelection.collapsed(offset: 6),
      ),
      const TextEditingValue(
        text: '- Item\n',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    expect(listResult.text, '- Item\n- ');

    final exitResult = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '- ',
        selection: TextSelection.collapsed(offset: 2),
      ),
      const TextEditingValue(
        text: '- \n',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    expect(exitResult.text, '\n');
    expect(exitResult.selection.extentOffset, 0);
  });
}

class _MemoryNotesRepository extends NotesRepository {
  NotePage? page;
  List<NoteRevision> revisions = <NoteRevision>[];
  bool failMarkdownSave = false;
  bool failRevisionRestore = false;
  bool delayNextMarkdownSave = false;
  Completer<void>? markdownSaveStarted;
  Completer<void>? releaseMarkdownSave;
  int activeMarkdownSaves = 0;
  int maximumConcurrentMarkdownSaves = 0;
  final List<String> savedBodies = <String>[];
  final List<String> attemptedMarkdownBodies = <String>[];
  final List<int> savedContentVersions = <int>[];
  final List<NoteAttachment> savedAttachments = <NoteAttachment>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<NotePage?> getPageById(String pageId) async =>
      page?.id == pageId ? page : null;

  @override
  Future<List<NoteRevision>> getPageRevisions(
    String pageId, {
    int limit = 20,
    int offset = 0,
  }) async => revisions
      .where((revision) => revision.pageId == pageId)
      .skip(offset)
      .take(limit)
      .toList(growable: false);

  @override
  Future<NotePage> restorePageRevision({
    required String pageId,
    required String revisionId,
    required int expectedContentVersion,
  }) async {
    if (failRevisionRestore) {
      throw StateError('simulated_revision_restore_failure');
    }
    final current = page;
    if (current == null || current.id != pageId) {
      throw StateError('Test note not found.');
    }
    if (current.contentVersion != expectedContentVersion) {
      throw NoteContentConflictException(
        expectedVersion: expectedContentVersion,
        actualVersion: current.contentVersion,
      );
    }
    final revision = revisions.firstWhere(
      (candidate) => candidate.id == revisionId,
    );
    page = current.copyWith(
      contentMd: revision.contentMd,
      contentVersion: current.contentVersion + 1,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
    return page!;
  }

  @override
  Future<NotePage> createPage({
    required String categoryId,
    String title = '',
    String? summary,
    String contentMd = '',
    String propertiesJson =
        '{"version":1,"aliases":[],"properties":[],"tags":[]}',
    String? coverLocalPath,
    DateTime? entryDate,
  }) async {
    final now = DateTime.utc(2026, 12, 10);
    page = NotePage(
      id: 'markdown-editor-test-page',
      categoryId: categoryId,
      title: title.trim(),
      summary: summary,
      propertiesJson: propertiesJson,
      contentMd: contentMd,
      coverLocalPath: coverLocalPath,
      entryDate: entryDate,
      createdAt: now,
      updatedAt: now,
    );
    return page!;
  }

  @override
  Future<NotePage> updatePageMetadata({
    required String pageId,
    required String title,
    String? summary,
  }) async {
    final current = page;
    if (current == null || current.id != pageId) {
      throw StateError('Test note not found.');
    }
    page = current.copyWith(
      title: title.trim(),
      summary: summary,
      clearSummary: summary == null,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
    return page!;
  }

  @override
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) async {
    activeMarkdownSaves++;
    if (activeMarkdownSaves > maximumConcurrentMarkdownSaves) {
      maximumConcurrentMarkdownSaves = activeMarkdownSaves;
    }
    try {
      if (delayNextMarkdownSave) {
        delayNextMarkdownSave = false;
        if (markdownSaveStarted != null && !markdownSaveStarted!.isCompleted) {
          markdownSaveStarted!.complete();
        }
        await releaseMarkdownSave?.future;
      }
      if (failMarkdownSave) {
        throw StateError('simulated Markdown save failure');
      }
      final current = page;
      if (current == null || current.id != pageId) {
        throw StateError('Test note not found.');
      }
      attemptedMarkdownBodies.add(contentMd);
      if (current.contentMd == contentMd) return current;
      if (current.contentVersion != expectedContentVersion) {
        throw NoteContentConflictException(
          expectedVersion: expectedContentVersion,
          actualVersion: current.contentVersion,
        );
      }
      page = current.copyWith(
        contentMd: contentMd,
        contentVersion: current.contentVersion + 1,
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      savedBodies.add(contentMd);
      savedContentVersions.add(page!.contentVersion);
      savedAttachments
        ..clear()
        ..addAll(attachments);
      return page!;
    } finally {
      activeMarkdownSaves--;
    }
  }
}
