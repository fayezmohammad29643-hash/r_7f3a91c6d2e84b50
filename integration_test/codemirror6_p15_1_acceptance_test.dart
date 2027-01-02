import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_webview_driver.dart';
import 'package:observant/features/notes/editor/host/webview_note_editor_host.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/models/note_revision.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';

final IntegrationTestWidgetsFlutterBinding _binding =
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();

void main() {
  testWidgets(
    'P15.1: real Android WebView saves, restores, recovers and reopens',
    (tester) async {
      final fixture = await _createFixture('journey');
      final hosts = <WebViewNoteEditorHost>[];
      try {
        await _mountLauncher(tester, fixture, hosts);
        await tester.tap(find.text('Open note'));
        await tester.pump();
        final host = hosts.single;
        await _waitUntil(
          tester,
          () async =>
              host.isReady &&
              host.acceptedSnapshot?.document == fixture.page.contentMd,
          reason: 'The production WebView Host did not open the SQLite source.',
        );

        final initial = host.acceptedSnapshot!;
        const edited =
            '# P15.1 acceptance\n\n'
            'مرحبا Observant 🙂\n\nneedle needle\n\nSource range target.\n';
        await host.replaceDocument(
          expectedDocumentId: initial.documentId,
          expectedSessionId: initial.sessionId,
          expectedRevision: initial.revision,
          markdown: edited,
          selectionAnchor: edited.length,
          selectionHead: edited.length,
        );
        final selectedText = 'Observant';
        final start = edited.indexOf(selectedText);
        await host.goToSourceRange(
          from: start,
          to: start + selectedText.length,
          expectedRevision: host.acceptedSnapshot!.revision,
        );
        await tester.pump();
        await _tapToolbar(tester, 'Bold');
        const bold =
            '# P15.1 acceptance\n\n'
            'مرحبا **Observant** 🙂\n\nneedle needle\n\nSource range target.\n';
        await _waitUntil(
          tester,
          () async => host.acceptedSnapshot?.document == bold,
          reason: 'The Bold toolbar command was not applied to CodeMirror.',
        );
        await _waitForDurableHostSnapshot(
          tester,
          host,
          fixture,
          'Bold transaction was not durably saved.',
        );

        await _tapToolbar(tester, 'Undo');
        await _waitUntil(
          tester,
          () async => host.acceptedSnapshot?.document == edited,
          reason: 'CodeMirror Undo did not restore the previous source.',
        );
        await _waitForDurableHostSnapshot(
          tester,
          host,
          fixture,
          'Undo transaction was not durably saved.',
        );
        await _tapToolbar(tester, 'Redo');
        await _waitUntil(
          tester,
          () async => host.acceptedSnapshot?.document == bold,
          reason: 'CodeMirror Redo did not restore the formatted source.',
        );
        await _waitForDurableHostSnapshot(
          tester,
          host,
          fixture,
          'Redo transaction was not durably saved.',
        );

        await tester.tap(find.byTooltip('Find and replace'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Find',
          ),
          'needle',
        );
        await tester.enterText(
          find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Replace with',
          ),
          'replaced',
        );
        await tester.tap(find.text('Replace all'));
        await tester.pump();
        await _waitUntil(
          tester,
          () async =>
              host.acceptedSnapshot?.document.contains('replaced replaced') ??
              false,
          reason: 'Find/Replace did not transact against the live WebView.',
        );
        await _waitForDurableHostSnapshot(
          tester,
          host,
          fixture,
          'Find/Replace transaction was not durably saved.',
        );

        for (final extension in ['Callout', 'Table', 'Math', 'Mermaid']) {
          await _tapToolbar(tester, extension);
          await _waitForDurableHostSnapshot(
            tester,
            host,
            fixture,
            '$extension transaction was not durably saved.',
          );
        }
        final combinedSource = host.acceptedSnapshot!.document;
        expect(combinedSource, contains('> [!NOTE]'));
        expect(combinedSource, contains('| Column | Column |'));
        expect(combinedSource, contains(r'$$'));
        expect(combinedSource, contains('~~~mermaid'));
        expect(combinedSource, contains('flowchart TD'));

        await _tapToolbar(tester, 'Preview');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('note-markdown-preview')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Edit'));
        await tester.pumpAndSettle();

        await _waitUntil(
          tester,
          () async =>
              (await fixture.repository.getPageById(fixture.page.id))
                  ?.contentMd ==
              combinedSource,
          reason: 'Autosave did not persist the accepted Host mirror.',
        );

        await tester.tap(find.byTooltip('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 1'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pump();
        const restored = '# Historical source\n\nنسخة محفوظة.';
        await _waitUntil(
          tester,
          () async => host.acceptedSnapshot?.document == restored,
          reason: 'Revision restore did not update the live CodeMirror source.',
        );
        await _waitUntil(
          tester,
          () async =>
              (await fixture.repository.getPageById(fixture.page.id))
                  ?.contentMd ==
              restored,
          reason: 'Revision restore did not commit Markdown to SQLite.',
        );

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        await _waitUntil(
          tester,
          () async =>
              (await fixture.repository.getPageById(fixture.page.id))
                  ?.contentMd ==
              restored,
          reason: 'The background lifecycle flush did not complete.',
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await _waitUntil(
          tester,
          () async =>
              host.isReady && host.acceptedSnapshot?.document == restored,
          reason: 'The editor did not remain healthy after resume.',
        );

        await host.simulateRendererTerminationForTesting();
        await _waitUntil(
          tester,
          () async =>
              host.isReady && host.acceptedSnapshot?.document == restored,
          reason: 'A new WebView did not restore the accepted mirror.',
        );

        await tester.tap(find.byTooltip('Back'));
        await _waitUntil(
          tester,
          () async => find.text('Open note').evaluate().isNotEmpty,
          reason: 'The editor route did not close after its final flush.',
        );
        expect(
          (await fixture.repository.getPageById(fixture.page.id))?.contentMd,
          restored,
        );

        await tester.tap(find.text('Open note'));
        await tester.pump();
        final reopenedHost = hosts.last;
        await _waitUntil(
          tester,
          () async =>
              reopenedHost.isReady &&
              reopenedHost.acceptedSnapshot?.document == restored,
          reason: 'Reopening did not load the committed SQLite Markdown.',
        );

        _binding.reportData = <String, dynamic>{
          'observant_p15_1_journey': <String, Object>{
            'result': 'PASS',
            'platform': Platform.operatingSystem,
            'database': 'temporary SQLite file; NotesSchema + NotesRepository',
            'editor': 'production screen + real Android WebViewNoteEditorHost',
            'verified': <String>[
              'SQLite open and live CodeMirror source',
              'Arabic and emoji source transaction',
              'source-range selection and Bold toolbar',
              'CodeMirror Undo and Redo',
              'live Find and Replace',
              'Callout, Table, Math and Mermaid coexistence',
              'Preview/Edit without disposing the Host surface',
              'autosave and durable SQLite read-back',
              'screen-driven revision restore',
              'background flush and resume health check',
              'Android renderer recreation and mirror recovery',
              'route close and fresh Host reopen from SQLite',
            ],
            'not_verified': <String>[
              'physical Gboard Arabic/IME composition and typing',
              'system clipboard interoperability',
              'global search navigation',
              'real managed-file attachment resolution',
              'process Force Stop before/after SQLite commit',
            ],
          },
        };
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (final host in hosts) {
          await host.dispose();
        }
        await fixture.database.close();
        await databaseFactory.deleteDatabase(fixture.databasePath);
      }
    },
    skip: !Platform.isAndroid,
  );

  testWidgets(
    'P15.1: stale editor revision cannot overwrite an external SQLite commit',
    (tester) async {
      final fixture = await _createFixture('conflict');
      final hosts = <WebViewNoteEditorHost>[];
      try {
        await _mountLauncher(tester, fixture, hosts);
        await tester.tap(find.text('Open note'));
        await tester.pump();
        final host = hosts.single;
        await _waitUntil(
          tester,
          () async => host.isReady,
          reason:
              'The WebView Host did not become ready for conflict acceptance.',
        );

        const externalSource = '# External writer\n\nLatest SQLite version.';
        await fixture.repository.saveMarkdownContent(
          pageId: fixture.page.id,
          contentMd: externalSource,
          expectedContentVersion: fixture.page.contentVersion,
        );
        final current = host.acceptedSnapshot!;
        await host.replaceDocument(
          expectedDocumentId: current.documentId,
          expectedSessionId: current.sessionId,
          expectedRevision: current.revision,
          markdown: '# Stale local writer\n\nMust not replace external source.',
          selectionAnchor: 0,
          selectionHead: 0,
        );

        await _waitUntil(
          tester,
          () async => find.text('Version conflict').evaluate().isNotEmpty,
          reason: 'The screen did not surface the SQLite version conflict.',
        );
        final committed = await fixture.repository.getPageById(fixture.page.id);
        expect(committed?.contentMd, externalSource);
        expect(committed?.contentVersion, 2);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (final host in hosts) {
          await host.dispose();
        }
        await fixture.database.close();
        await databaseFactory.deleteDatabase(fixture.databasePath);
      }
    },
    skip: !Platform.isAndroid,
  );

  testWidgets(
    'P15-Bridge-04: real Android MethodChannel survives History, delayed ACK, overflow and SQLite reopen',
    (tester) async {
      final fixture = await _createFixture('bridge04');
      final hosts = <WebViewNoteEditorHost>[];
      final drivers = <_BridgeControlledAndroidDriver>[];

      WebViewNoteEditorHost createControlledHost() {
        return WebViewNoteEditorHost(
          driverFactory: ({required surfaceKey}) {
            final driver = _BridgeControlledAndroidDriver(
              surfaceKey: surfaceKey,
            );
            drivers.add(driver);
            return driver;
          },
        );
      }

      try {
        await _mountLauncher(
          tester,
          fixture,
          hosts,
          hostFactory: createControlledHost,
        );
        await tester.tap(find.text('Open note'));
        await tester.pump();
        final host = hosts.single;
        await _waitUntil(
          tester,
          () async =>
              host.isReady &&
              host.acceptedSnapshot?.document == fixture.page.contentMd,
          reason: 'The real Android WebView/MethodChannel did not initialize.',
        );
        final driver = drivers.single;

        // Build 50 distinct, real CodeMirror history transactions. The pause
        // intentionally exceeds CodeMirror's default history group delay so
        // every replacement remains independently undoable.
        final seeds = List<String>.generate(
          50,
          (index) => 'bridge-seed-${index.toString().padLeft(3, '0')}',
        );
        final edited = <String>[
          for (var index = 0; index < seeds.length; index++)
            'bridge-edited-${index.toString().padLeft(3, '0')}',
        ];
        final historySource = seeds.join('\n');
        var current = host.acceptedSnapshot!;
        await host.replaceDocument(
          expectedDocumentId: current.documentId,
          expectedSessionId: current.sessionId,
          expectedRevision: current.revision,
          markdown: historySource,
          selectionAnchor: 0,
          selectionHead: 0,
        );

        for (var index = 0; index < seeds.length; index++) {
          current = host.acceptedSnapshot!;
          final count = await host.replaceAllInDocument(
            query: seeds[index],
            replacement: edited[index],
            expectedRevision: current.revision,
          );
          expect(count, 1, reason: 'History seed $index was not replaced.');
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 550)),
          );
        }
        final editedHistorySource = edited.join('\n');
        expect(host.acceptedSnapshot?.document, editedHistorySource);

        // Fifty Undo followed by fifty Redo commands = 100 consecutive real
        // CodeMirror History operations, each checked against the Dart mirror.
        for (var index = 0; index < 50; index++) {
          final result = await host.executeCommand(NoteEditorCommand.undo);
          expect(
            result.applied,
            isTrue,
            reason: 'Undo $index was not applied.',
          );
          expect(
            result.synchronization,
            NoteEditorCommandSynchronization.complete,
            reason: 'Undo $index did not synchronize with the Dart mirror.',
          );
        }
        expect(host.acceptedSnapshot?.document, historySource);
        for (var index = 0; index < 50; index++) {
          final result = await host.executeCommand(NoteEditorCommand.redo);
          expect(
            result.applied,
            isTrue,
            reason: 'Redo $index was not applied.',
          );
          expect(
            result.synchronization,
            NoteEditorCommandSynchronization.complete,
            reason: 'Redo $index did not synchronize with the Dart mirror.',
          );
        }
        expect(host.acceptedSnapshot?.document, editedHistorySource);

        // One Replace All creates a single ChangeBatch containing three
        // disjoint ranges; verify its atomic result at both bridge endpoints.
        current = host.acceptedSnapshot!;
        await host.replaceDocument(
          expectedDocumentId: current.documentId,
          expectedSessionId: current.sessionId,
          expectedRevision: current.revision,
          markdown: 'multi-alpha / multi-beta / multi-gamma',
          selectionAnchor: 0,
          selectionHead: 0,
        );
        current = host.acceptedSnapshot!;
        final multiCount = await host.replaceAllInDocument(
          query: 'multi',
          replacement: 'range',
          expectedRevision: current.revision,
        );
        expect(multiCount, 3);
        expect(
          host.acceptedSnapshot?.document,
          'range-alpha / range-beta / range-gamma',
        );

        // Hold a real Snapshot after it has crossed Android's native
        // JavascriptInterface and MethodChannel. A newer CodeMirror
        // transaction is delivered first; the stale Snapshot must not roll
        // the accepted Dart mirror backwards.
        driver.holdNextSnapshot = true;
        final snapshotFuture = host.requestSnapshot(
          timeout: const Duration(seconds: 12),
        );
        await driver.waitForHeldSnapshot();
        final heldSnapshot = jsonDecode(driver.heldSnapshot!) as Map;
        final heldRevision = heldSnapshot['sequence'] as int;
        final changeResult = await driver.runJavaScriptReturningResult(
          'window.ObservantCodeMirror.replaceAll('
          '${jsonEncode({'query': 'range-alpha', 'replacement': 'snapshot-race', 'expectedRevision': heldRevision})});',
        );
        expect(changeResult, anyOf(1, '1'));
        await _waitUntil(
          tester,
          () async =>
              (host.acceptedSnapshot?.revision ?? 0) > heldRevision &&
              (host.acceptedSnapshot?.document.contains('snapshot-race') ??
                  false),
          reason:
              'The post-Snapshot transaction did not reach the Dart mirror.',
        );
        driver.releaseHeldSnapshot();
        final reconciledSnapshot = await snapshotFuture;
        expect(reconciledSnapshot.revision, greaterThan(heldRevision));
        expect(reconciledSnapshot.document, contains('snapshot-race'));
        expect(host.isReady, isTrue);

        // Delay the Dart->JavaScript ACK after a real MethodChannel delivery.
        // Generate 40 synchronous CodeMirror transactions in one WebView
        // task: the single in-flight batch plus bounded FIFO must overflow,
        // then Snapshot Recovery must reconcile the full authoritative text.
        current = host.acceptedSnapshot!;
        final overflowTokens = List<String>.generate(
          40,
          (index) => 'overflow-${index.toString().padLeft(3, '0')}',
        );
        final overflowDocument = overflowTokens.join('\n');
        await host.replaceDocument(
          expectedDocumentId: current.documentId,
          expectedSessionId: current.sessionId,
          expectedRevision: current.revision,
          markdown: overflowDocument,
          selectionAnchor: 0,
          selectionHead: 0,
        );
        current = host.acceptedSnapshot!;
        driver.acknowledgementDelay = const Duration(milliseconds: 1200);
        final operations = <Map<String, String>>[
          for (var index = 0; index < overflowTokens.length; index++)
            <String, String>{
              'query': overflowTokens[index],
              'replacement': 'recovered-${index.toString().padLeft(3, '0')}',
            },
        ];
        final overflowScript =
            '''
          (() => {
            let expectedRevision = ${current.revision};
            const operations = ${jsonEncode(operations)};
            for (const operation of operations) {
              const count = window.ObservantCodeMirror.replaceAll({
                query: operation.query,
                replacement: operation.replacement,
                expectedRevision,
              });
              if (count !== 1) {
                return JSON.stringify({failedAt: expectedRevision, count});
              }
              expectedRevision += 1;
            }
            return JSON.stringify({completed: operations.length, expectedRevision});
          })()
        ''';
        final scriptResult = await driver.runJavaScriptReturningResult(
          overflowScript,
        );
        expect(scriptResult, isNotNull);
        await _waitUntil(
          tester,
          () async => driver.overflowMessages.any(
            (message) => message['reason'] == 'max_pending_batches',
          ),
          reason: 'The real bounded Outbox did not report max_pending_batches.',
        );

        final recoveredDocument = List<String>.generate(
          40,
          (index) => 'recovered-${index.toString().padLeft(3, '0')}',
        ).join('\n');
        await _waitUntil(
          tester,
          () async =>
              host.isReady &&
              host.acceptedSnapshot?.document == recoveredDocument,
          reason: 'Snapshot Recovery did not reconcile all 40 queued edits.',
          attempts: 300,
        );
        expect(driver.delayedAcknowledgementCalls, greaterThan(0));
        await _waitUntil(
          tester,
          () async =>
              driver.delayedAcknowledgementResults.any((accepted) => !accepted),
          reason: 'The delayed pre-Snapshot ACK was not safely rejected.',
          attempts: 100,
        );
        driver.acknowledgementDelay = Duration.zero;

        // Verify the exact recovered source is durable in SQLite, then close
        // the route and create a fresh real WebView/Host from that DB row.
        await _waitUntil(
          tester,
          () async =>
              (await fixture.repository.getPageById(fixture.page.id))
                  ?.contentMd ==
              recoveredDocument,
          reason: 'The recovered accepted Mirror was not saved to SQLite.',
          attempts: 300,
        );
        await tester.tap(find.byTooltip('Back'));
        await _waitUntil(
          tester,
          () async => find.text('Open note').evaluate().isNotEmpty,
          reason: 'The bridge acceptance route did not close.',
        );
        await tester.tap(find.text('Open note'));
        await tester.pump();
        final reopenedHost = hosts.last;
        await _waitUntil(
          tester,
          () async =>
              reopenedHost.isReady &&
              reopenedHost.acceptedSnapshot?.document == recoveredDocument,
          reason: 'Fresh Android WebView did not reopen the exact SQLite text.',
        );
        expect(
          (await fixture.repository.getPageById(fixture.page.id))?.contentMd,
          recoveredDocument,
        );

        _binding.reportData = <String, dynamic>{
          'observant_p15_bridge_04': <String, Object>{
            'result': 'PASS',
            'platform': Platform.operatingSystem,
            'transport': 'Android WebView JavascriptInterface + MethodChannel',
            'persistence': 'temporary SQLite + NotesSchema + NotesRepository',
            'history_operations': 100,
            'history_transactions': 50,
            'multi_range_change_count': 3,
            'snapshot_during_new_change': 'PASS',
            'delayed_ack_ms': 1200,
            'outbox_overflow_reason': 'max_pending_batches',
            'overflow_recovered_transactions': 40,
            'late_ack_rejected_after_snapshot': true,
            'sqlite_readback_and_fresh_webview_reopen': 'PASS',
          },
        };
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (final host in hosts) {
          await host.dispose();
        }
        await fixture.database.close();
        await databaseFactory.deleteDatabase(fixture.databasePath);
      }
    },
    skip: !Platform.isAndroid,
  );
}

Future<_P15Fixture> _createFixture(String suffix) async {
  final databasePath = path.join(
    await getDatabasesPath(),
    'observant_p15_1_' +
        suffix +
        '_' +
        DateTime.now().microsecondsSinceEpoch.toString() +
        '.db',
  );
  await databaseFactory.deleteDatabase(databasePath);
  final database = await openDatabase(
    databasePath,
    version: 1,
    onConfigure: (db) async {
      await db.execute('PRAGMA foreign_keys = ON');
    },
  );
  await NotesSchema.create(database);
  final now = DateTime.now().toUtc();
  final category = NoteCategory(
    id: 'p15-1-category-$suffix',
    name: 'P15.1 acceptance',
    createdAt: now,
    updatedAt: now,
  );
  final page = NotePage(
    id: 'p15-1-page-$suffix',
    categoryId: category.id,
    title: 'P15.1 end-to-end acceptance',
    summary: 'Temporary integration-test fixture',
    contentMd: 'Persisted source from SQLite.',
    contentVersion: 1,
    createdAt: now,
    updatedAt: now,
  );
  await database.insert('note_categories', category.toMap());
  await database.insert('note_pages', page.toMap());
  final repository = NotesRepository(database: database);
  await repository.initialize();
  await database.insert(
    'note_revisions',
    NoteRevision(
      id: 'p15-1-revision-$suffix',
      pageId: page.id,
      revisionNumber: 1,
      contentMd: '# Historical source\n\nنسخة محفوظة.',
      createdAt: now.subtract(const Duration(days: 1)),
    ).toMap(),
  );
  return _P15Fixture(
    database: database,
    databasePath: databasePath,
    repository: repository,
    category: category,
    page: page,
  );
}

Future<void> _mountLauncher(
  WidgetTester tester,
  _P15Fixture fixture,
  List<WebViewNoteEditorHost> hosts, {
  WebViewNoteEditorHost Function()? hostFactory,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () {
                final host = hostFactory?.call() ?? WebViewNoteEditorHost();
                hosts.add(host);
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => NoteMarkdownEditorScreen(
                      category: fixture.category,
                      page: fixture.page,
                      repository: fixture.repository,
                      editorHost: host,
                    ),
                  ),
                );
              },
              child: const Text('Open note'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _waitForDurableHostSnapshot(
  WidgetTester tester,
  WebViewNoteEditorHost host,
  _P15Fixture fixture,
  String reason,
) async {
  await _waitUntil(tester, () async {
    final accepted = host.acceptedSnapshot?.document;
    if (accepted == null) return false;
    final saved = await fixture.repository.getPageById(fixture.page.id);
    return saved?.contentMd == accepted;
  }, reason: reason);
}

Future<void> _tapToolbar(WidgetTester tester, String tooltip) async {
  final finder = find.byTooltip(tooltip);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _waitUntil(
  WidgetTester tester,
  Future<bool> Function() condition, {
  required String reason,
  int attempts = 180,
}) async {
  for (var attempt = 0; attempt < attempts; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (await condition()) return;
  }
  throw TestFailure(reason);
}

class _P15Fixture {
  const _P15Fixture({
    required this.database,
    required this.databasePath,
    required this.repository,
    required this.category,
    required this.page,
  });

  final Database database;
  final String databasePath;
  final NotesRepository repository;
  final NoteCategory category;
  final NotePage page;
}

class _BridgeControlledAndroidDriver implements NoteEditorWebViewDriver {
  _BridgeControlledAndroidDriver({required Key surfaceKey})
    : _delegate = AndroidNoteEditorWebViewDriver(surfaceKey: surfaceKey);

  final AndroidNoteEditorWebViewDriver _delegate;
  ValueChanged<String>? _messageHandler;
  Completer<void>? _heldSnapshotCompleter;
  String? _heldSnapshot;

  Duration acknowledgementDelay = Duration.zero;
  bool holdNextSnapshot = false;
  int delayedAcknowledgementCalls = 0;
  final List<bool> delayedAcknowledgementResults = <bool>[];
  final List<Map<String, dynamic>> overflowMessages = <Map<String, dynamic>>[];

  String? get heldSnapshot => _heldSnapshot;

  Future<void> waitForHeldSnapshot() {
    final completer = _heldSnapshotCompleter ??= Completer<void>();
    return completer.future.timeout(const Duration(seconds: 10));
  }

  void releaseHeldSnapshot() {
    final message = _heldSnapshot;
    final handler = _messageHandler;
    if (message == null || handler == null) {
      throw StateError('no_held_snapshot_to_release');
    }
    _heldSnapshot = null;
    handler(message);
  }

  @override
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required VoidCallback onRendererGone,
    required ValueChanged<String> onMessage,
  }) async {
    _messageHandler = onMessage;
    await _delegate.configure(
      onPageStarted: onPageStarted,
      onMainFrameError: onMainFrameError,
      onRendererGone: onRendererGone,
      onMessage: (message) {
        final decoded = jsonDecode(message);
        if (decoded is Map<String, dynamic>) {
          if (decoded['type'] == 'outboxOverflow') {
            overflowMessages.add(decoded);
          }
          if (decoded['type'] == 'snapshot' && holdNextSnapshot) {
            holdNextSnapshot = false;
            _heldSnapshot = message;
            (_heldSnapshotCompleter ??= Completer<void>()).complete();
            return;
          }
        }
        onMessage(message);
      },
    );
  }

  @override
  Future<void> loadEditorAsset() => _delegate.loadEditorAsset();

  @override
  Future<void> runJavaScript(String source) => _delegate.runJavaScript(source);

  @override
  Future<Object?> runJavaScriptReturningResult(String source) async {
    final isAcknowledgement = source.contains(
      'acknowledgeChangeBatchWithDiagnostics(',
    );
    if (isAcknowledgement && acknowledgementDelay > Duration.zero) {
      delayedAcknowledgementCalls++;
      await Future<void>.delayed(acknowledgementDelay);
    }
    final result = await _delegate.runJavaScriptReturningResult(source);
    if (isAcknowledgement && result is String) {
      try {
        final decoded = jsonDecode(result);
        if (decoded is Map<String, dynamic> && decoded['accepted'] is bool) {
          delayedAcknowledgementResults.add(decoded['accepted'] as bool);
        }
      } on FormatException {
        // The Host validates the complete response; the test only records
        // whether this real Outbox ACK was accepted.
      }
    }
    return result;
  }

  @override
  Future<void> requestNativeFocus() => _delegate.requestNativeFocus();

  @override
  Future<void> showKeyboard() => _delegate.showKeyboard();

  @override
  Future<void> hideKeyboard() => _delegate.hideKeyboard();

  @override
  Future<void> dispose() => _delegate.dispose();

  @override
  Widget buildSurface() => _delegate.buildSurface();
}
