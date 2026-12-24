import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/note_markdown_autosave_coordinator.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../../../core/database/local_user_db.dart';
import 'codemirror6_renderer_lifecycle_qa.dart';
import 'p07_process_crash_qa_screen.dart';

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
            FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const P07ProcessCrashQaScreen(),
                ),
              ),
              icon: const Icon(Icons.dangerous_outlined),
              label: const Text('اختبار تحطم العملية (Instrumentation)'),
            ),
            const SizedBox(height: 20),
            const Text(
              'Force Stop قبل Commit وحقن Crash للعملية يحتاجان متحكماً خارج التطبيق (Android instrumentation). لا يمكن لتطبيق Android أن يفرض Force Stop على نفسه.',
              textAlign: TextAlign.center,
            ),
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
  Map<String, Object?>? _report;

  Future<void> _record(
    String name,
    Future<String> Function() action,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final details = await action();
      watch.stop();
      _results.add(_QaResult(name, 'PASS', details, watch.elapsedMilliseconds));
    } catch (error) {
      watch.stop();
      _results.add(
        _QaResult(name, 'FAIL', error.toString(), watch.elapsedMilliseconds),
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
      _status = 'جارٍ تشغيل اختبارات الحفظ والاستعادة…';
    });

    final repository = NotesRepository();
    NotePage? page;
    var expectedMarkdown = '# P07 QA\n\nSQLite commit marker: P07-COMMIT-OK.';

    try {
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
    } catch (_) {
      // Individual failure is already captured. Continue to generate a report.
    }

    final processPreferences = await SharedPreferences.getInstance();
    const processCases = <String>[
      'force_stop_before_commit',
      'force_stop_after_commit',
      'process_crash_before_commit',
      'process_crash_after_commit',
    ];
    for (final testName in processCases) {
      final result = processPreferences.getString('p07_result_$testName') ?? 'NOT_RUN';
      _results.add(
        _QaResult(
          testName,
          result,
          result == 'PASS'
              ? 'Instrumentation restarted the app; expected SQLite content and PRAGMA integrity_check were verified.'
              : result == 'FAIL'
                  ? 'Instrumentation recovery assertion or SQLite integrity check failed.'
                  : 'Run the Android Instrumentation test APK to execute this process-boundary case.',
          0,
        ),
      );
    }

    final passed = _results.where((r) => r.status == 'PASS').length;
    final failed = _results.where((r) => r.status == 'FAIL').length;
    final notRun = _results.where((r) => r.status == 'NOT_RUN').length;
    final report = <String, Object?>{
      'schema_version': 1,
      'suite': 'Observant P07 Android QA',
      'created_at_utc': DateTime.now().toUtc().toIso8601String(),
      'platform': Platform.operatingSystem,
      'platform_version': Platform.operatingSystemVersion,
      'flutter_target': defaultTargetPlatform.name,
      'application_id': 'com.example.observant.p07qa',
      'database_isolation': 'Android application sandbox; distinct applicationId',
      'results': _results.map((r) => r.toJson()).toList(),
      'summary': {
        'passed': passed,
        'failed': failed,
        'not_run': notRun,
        'overall': failed > 0
            ? 'FAIL'
            : notRun > 0
                ? 'PASS_WITH_EXTERNAL_GATES_PENDING'
                : 'PASS',
      },
      'privacy': 'No note body, title, email, account data, or database path is exported.',
    };
    final directory = await getTemporaryDirectory();
    final jsonFile = File(
      '${directory.path}/observant-p07-report-${DateTime.now().millisecondsSinceEpoch}.json',
    );
    final htmlFile = File(jsonFile.path.replaceFirst('.json', '.html'));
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
      '<h1>Observant P07 QA</h1><p>Passed: $passed · Failed: $failed</p>'
      '<table border="1" cellpadding="6"><thead><tr><th>Test</th><th>Status</th><th>Details</th><th>ms</th></tr></thead><tbody>$rows</tbody></table></html>',
      flush: true,
    );
    if (!mounted) return;
    setState(() {
      _report = report;
      _jsonPath = jsonFile.path;
      _htmlPath = htmlFile.path;
      _status = 'اكتمل الاختبار: $passed ناجح، $failed فاشل، $notRun غير منفذ.';
      _running = false;
    });
  }

  Future<void> _shareReport() async {
    final jsonPath = _jsonPath;
    final htmlPath = _htmlPath;
    if (jsonPath == null || htmlPath == null) return;
    await Share.shareXFiles(
      [XFile(jsonPath), XFile(htmlPath)],
      text: 'Observant P07 QA report (JSON + HTML)',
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
              label: const Text('مشاركة التقرير JSON + HTML'),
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
          const SizedBox(height: 12),
          const Text(
            'ملاحظة: لا تُسجل اختبارات Force Stop وCrash كناجحة إلا بعد تنفيذ Android Instrumentation والتحقق من SQLite بعد إعادة التشغيل.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
