import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/note_markdown_autosave_coordinator.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../services/note_log_service.dart';
import '../../../core/database/local_user_db.dart';
import 'codemirror6_renderer_lifecycle_qa.dart';

class P07QaHomeScreen extends StatelessWidget {
  const P07QaHomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Observant P07 QA')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'اختبارات حفظ واستعادة الملاحظات على قاعدة بيانات مستقلة عن التطبيق الأصلي.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const P07RepositoryQaScreen(),
                ),
              ),
              icon: const Icon(Icons.storage_outlined),
              label: const Text('تشغيل اختبارات SQLite وAutosave'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CodeMirrorRendererLifecycleQaScreen(),
                ),
              ),
              icon: const Icon(Icons.web_asset_outlined),
              label: const Text('اختبار تعطل WebView Renderer'),
            ),
            const SizedBox(height: 12),
          ],
        ),
      );
}

class _QaResult {
  const _QaResult(this.name, this.status, this.details, this.elapsedMs);

  final String name;
  final String status;
  final String details;
  final int elapsedMs;

  Map<String, Object?> toJson() => {
        'name': name,
        'status': status,
        'details': details,
        'elapsed_ms': elapsedMs,
      };
}

class P07RepositoryQaScreen extends StatefulWidget {
  const P07RepositoryQaScreen({super.key});

  @override
  State<P07RepositoryQaScreen> createState() => _P07RepositoryQaScreenState();
}

class _P07RepositoryQaScreenState extends State<P07RepositoryQaScreen> {
  final List<_QaResult> _results = [];
  bool _running = false;
  String _status = 'جاهز. قاعدة البيانات هنا تخص تطبيق QA فقط.';
  String? _jsonPath;
  String? _htmlPath;
  String? _diagnosticsPath;
  Map<String, Object?>? _report;

  Future<void> _record(
    String name,
    Future<String> Function() action,
  ) async {
    final watch = Stopwatch()..start();
    final diagnostics = NoteLogService.instance;
    final span = diagnostics.beginSpan(
      scope: 'p07.sqlite_qa',
      operation: 'p07_$name',
    );
    try {
      final details = await action();
      watch.stop();
      span.succeed();
      _results.add(_QaResult(name, 'PASS', details, watch.elapsedMilliseconds));
    } catch (error, stackTrace) {
      watch.stop();
      span.fail(error, stackTrace);
      _results.add(
        _QaResult(
          name,
          'FAIL',
          'Operation failed (${error.runtimeType}). See the correlated diagnostics event.',
          watch.elapsedMilliseconds,
        ),
      );
      rethrow;
    }
  }

  Future<void> _runTests() async {
    if (_running) return;
    setState(() {
      _running = true;
      _results.clear();
      _report = null;
      _diagnosticsPath = null;
      _status = 'جارٍ تشغيل اختبارات الحفظ والاستعادة…';
    });

    final diagnostics = NoteLogService.instance;
    var diagnosticsStartSequence = 0;
    final repository = NotesRepository();
    NotePage? page;
    var expectedMarkdown = '# P07 QA\n\nSQLite commit marker: P07-COMMIT-OK.';

    try {
      await diagnostics.initialize();
      if (!diagnostics.isStorageReady || diagnostics.storageError != null) {
        throw StateError('P07 diagnostics storage is unavailable.');
      }
      diagnosticsStartSequence = diagnostics.entries.isEmpty
          ? 0
          : diagnostics.entries.last.sequence + 1;
      diagnostics.log(
        level: 'info',
        scope: 'p07.sqlite_qa',
        event: 'p07_qa_started',
      );
      await _record('diagnostics_health_check', () async {
        await diagnostics.runHealthCheck();
        if (!diagnostics.isStorageReady ||
            diagnostics.storageError != null ||
            diagnostics.pendingEntryCount != 0) {
          throw StateError('Diagnostics health check did not drain its log.');
        }
        return 'Diagnostics storage is writable and its queue is drained.';
      });

      await _record('repository_initialize', () async {
        await repository.initialize();
        return 'NotesRepository initialized.';
      });

      await _record('create_or_reuse_qa_note', () async {
        final db = await LocalUserDB.instance.database;
        final rows = await db.query(
          'note_pages',
          where: 'title = ? AND deleted_at IS NULL',
          whereArgs: const ['P07 QA — Isolated Test Note'],
          limit: 1,
        );
        if (rows.isEmpty) {
          page = await repository.createPage(
            categoryId: NoteCategory.defaultJournalId,
            title: 'P07 QA — Isolated Test Note',
            contentMd: 'P07 QA seed.',
          );
        } else {
          page = NotePage.fromMap(rows.single);
        }
        return 'QA note ready; page id is not included in the report.';
      });

      await _record('sqlite_repository_commit', () async {
        final saved = await repository.saveMarkdownContent(
          pageId: page!.id,
          contentMd: expectedMarkdown,
          expectedContentVersion: page!.contentVersion,
        );
        page = saved;
        final reread = await repository.getPageById(page!.id);
        if (reread?.contentMd != expectedMarkdown) {
          throw StateError('Committed Markdown did not round-trip exactly.');
        }
        return 'Repository save completed and exact Markdown was read back.';
      });

      await _record('autosave_flush_to_repository', () async {
        expectedMarkdown =
            '# P07 QA\n\nAutosave marker: AUTOSAVE-FLUSH-OK.\nالعربية + English + 🙂';
        final coordinator = NoteMarkdownAutosaveCoordinator<String>(
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
          captureSnapshot: () => expectedMarkdown,
          persistSnapshot: (snapshot) async {
            page = await repository.saveMarkdownContent(
              pageId: page!.id,
              contentMd: snapshot,
              expectedContentVersion: page!.contentVersion,
            );
          },
        );
        coordinator.markDirty();
        await coordinator.flush();
        coordinator.dispose();
        final reread = await repository.getPageById(page!.id);
        if (reread?.contentMd != expectedMarkdown) {
          throw StateError('Autosave flush did not persist the latest snapshot.');
        }
        return 'Flush awaited repository commit; Unicode content matched exactly.';
      });

      await _record('database_close_reopen_recovery', () async {
        await LocalUserDB.instance.close();
        final reread = await repository.getPageById(page!.id);
        if (reread?.contentMd != expectedMarkdown) {
          throw StateError('Content was not available after DB close/reopen.');
        }
        page = reread;
        return 'Database was closed and reopened; committed content matched.';
      });

      await _record('sqlite_integrity_check', () async {
        final db = await LocalUserDB.instance.database;
        final rows = await db.rawQuery('PRAGMA integrity_check');
        final result = rows.isEmpty ? '' : rows.first.values.first.toString();
        if (result.toLowerCase() != 'ok') {
          throw StateError('PRAGMA integrity_check returned: $result');
        }
        return 'PRAGMA integrity_check = ok.';
      });
    } catch (error, stackTrace) {
      // Individual failure is already captured. Keep a safe summary and the
      // diagnostics timeline even when a stage aborts the remaining suite.
      if (_results.isEmpty || _results.last.status != 'FAIL') {
        _results.add(
          _QaResult(
            'qa_suite',
            'FAIL',
            'Suite aborted (${error.runtimeType}).',
            0,
          ),
        );
      }
      diagnostics.log(
        level: 'error',
        scope: 'p07.sqlite_qa',
        event: 'p07_qa_suite_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }

    diagnostics.log(
      level: 'info',
      scope: 'p07.sqlite_qa',
      event: 'p07_qa_suite_finished',
      metadata: {
        'passed': _results.where((r) => r.status == 'PASS').length,
        'failed': _results.where((r) => r.status == 'FAIL').length,
      },
    );
    await diagnostics.flush();
    final diagnosticFlushHealthy = diagnostics.isStorageReady &&
        diagnostics.storageError == null &&
        diagnostics.pendingEntryCount == 0 &&
        diagnostics.persistenceFailureCount == 0;
    if (!diagnosticFlushHealthy) {
      _results.add(
        const _QaResult(
          'diagnostics_flush',
          'FAIL',
          'Diagnostics log could not be durably flushed.',
          0,
        ),
      );
    } else {
      _results.add(
        const _QaResult(
          'diagnostics_flush',
          'PASS',
          'All QA diagnostics events were flushed to durable storage.',
          0,
        ),
      );
    }

    final passed = _results.where((r) => r.status == 'PASS').length;
    final failed = _results.where((r) => r.status == 'FAIL').length;
    const plannedStages = <String>{
      'diagnostics_health_check',
      'repository_initialize',
      'create_or_reuse_qa_note',
      'sqlite_repository_commit',
      'autosave_flush_to_repository',
      'database_close_reopen_recovery',
      'sqlite_integrity_check',
      'diagnostics_flush',
    };
    final notRun = plannedStages
        .where((stage) => !_results.any((result) => result.name == stage))
        .length;
    final diagnosticEntries = diagnostics.entries
        .where(
          (entry) =>
              entry.sequence >= diagnosticsStartSequence &&
              entry.scope == 'p07.sqlite_qa',
        )
        .toList(growable: false);
    final report = <String, Object?>{
      'schema_version': 1,
      'suite': 'Observant P07 Android QA',
      'created_at_utc': DateTime.now().toUtc().toIso8601String(),
      'platform': Platform.operatingSystem,
      'platform_version': Platform.operatingSystemVersion,
      'flutter_target': defaultTargetPlatform.name,
      'build_mode': kReleaseMode ? 'release' : kProfileMode ? 'profile' : 'debug',
      'application_id': 'com.example.observant.p07qa',
      'database_isolation': 'Android application sandbox; distinct applicationId',
      'results': _results.map((r) => r.toJson()).toList(),
      'diagnostics': {
        'storage_ready': diagnostics.isStorageReady,
        'pending_entries': diagnostics.pendingEntryCount,
        'persisted_entries_process_total': diagnostics.persistedEntryCount,
        'persistence_failures': diagnostics.persistenceFailureCount,
        'dropped_entries': diagnostics.droppedEntryCount,
        'corrupt_records': diagnostics.corruptRecordCount,
        'exported_event_count': diagnosticEntries.length,
        'log_scope': 'p07.sqlite_qa',
      },
      'persistence_scope': {
        'repository': 'NotesRepository',
        'database': 'SQLite',
        'reopen': 'Database connection close/reopen within the same process',
        'content_verification': 'Exact Markdown string comparison; body is not exported.',
      },
      'summary': {
        'passed': passed,
        'failed': failed,
        'not_run': notRun,
        'overall': failed > 0 || notRun > 0 ? 'FAIL' : 'PASS',
      },
      'privacy': 'No note body, title, email, account data, or database path is exported.',
    };
    final directory = await getTemporaryDirectory();
    final jsonFile = File(
      '${directory.path}/observant-p07-report-${DateTime.now().millisecondsSinceEpoch}.json',
    );
    final htmlFile = File(jsonFile.path.replaceFirst('.json', '.html'));
    final diagnosticsFile = File(jsonFile.path.replaceFirst('.json', '.jsonl'));
    await jsonFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true,
    );
    final rows = _results.map((r) {
      final name = const HtmlEscape().convert(r.name);
      final status = const HtmlEscape().convert(r.status);
      final details = const HtmlEscape().convert(r.details);
      return '<tr><td>$name</td><td>$status</td><td>$details</td><td>${r.elapsedMs}</td></tr>';
    }).join();
    await htmlFile.writeAsString(
      '<!doctype html><html lang="en"><meta charset="utf-8"><title>Observant P07 QA</title>'
      '<h1>Observant P07 QA</h1><p>Passed: $passed · Failed: $failed · Not run: $notRun</p>'
      '<table border="1" cellpadding="6"><thead><tr><th>Test</th><th>Status</th><th>Details</th><th>ms</th></tr></thead><tbody>$rows</tbody></table></html>',
      flush: true,
    );
    await diagnosticsFile.writeAsString(
      diagnosticEntries.map((entry) => jsonEncode(entry.toJson())).join('\n'),
      flush: true,
    );
    if (!mounted) return;
    setState(() {
      _report = report;
      _jsonPath = jsonFile.path;
      _htmlPath = htmlFile.path;
      _diagnosticsPath = diagnosticsFile.path;
      _status = 'اكتمل الاختبار: $passed ناجح، $failed فاشل، $notRun لم يُنفذ.';
      _running = false;
    });
  }

  Future<void> _shareReport() async {
    final jsonPath = _jsonPath;
    final htmlPath = _htmlPath;
    final diagnosticsPath = _diagnosticsPath;
    if (jsonPath == null || htmlPath == null || diagnosticsPath == null) return;
    await Share.shareXFiles(
      [XFile(jsonPath), XFile(htmlPath), XFile(diagnosticsPath)],
      text: 'Observant P07 QA report (JSON + HTML + diagnostics JSONL)',
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _report?['summary'] as Map<String, Object?>?;
    return Scaffold(
      appBar: AppBar(title: const Text('P07 — SQLite & Autosave QA')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(_status, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _running ? null : _runTests,
            icon: const Icon(Icons.play_arrow),
            label: Text(_running ? 'جارٍ التشغيل…' : 'Run P07 Tests'),
          ),
          if (summary != null) ...[
            const SizedBox(height: 8),
            Text(
              'PASS: ${summary['passed']}  •  FAIL: ${summary['failed']}  •  NOT RUN: ${summary['not_run']}',
              textAlign: TextAlign.center,
            ),
            OutlinedButton.icon(
              onPressed: _shareReport,
              icon: const Icon(Icons.ios_share),
              label: const Text('مشاركة التقرير JSON + HTML + Logs'),
            ),
          ],
          const Divider(),
          for (final result in _results)
            ListTile(
              dense: true,
              leading: Icon(
                result.status == 'PASS'
                    ? Icons.check_circle
                    : result.status == 'FAIL'
                        ? Icons.error
                        : Icons.pending,
                color: result.status == 'PASS'
                    ? Colors.green
                    : result.status == 'FAIL'
                        ? Colors.red
                        : null,
              ),
              title: Text(result.name),
              subtitle: Text(result.details),
              trailing: Text(result.status),
            ),
        ],
      ),
    );
  }
}
