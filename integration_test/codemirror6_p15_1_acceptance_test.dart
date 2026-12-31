import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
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
  List<WebViewNoteEditorHost> hosts,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () {
                final host = WebViewNoteEditorHost();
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
