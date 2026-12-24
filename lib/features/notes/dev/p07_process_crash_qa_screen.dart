import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../../../core/database/local_user_db.dart';

/// Destructive process/SQLite acceptance surface for the isolated P07 QA APK.
class P07ProcessCrashQaScreen extends StatefulWidget {
  const P07ProcessCrashQaScreen({super.key});

  @override
  State<P07ProcessCrashQaScreen> createState() =>
      _P07ProcessCrashQaScreenState();
}

class _P07ProcessCrashQaScreenState extends State<P07ProcessCrashQaScreen> {
  static const _channel = MethodChannel('observant/p07_process_qa');
  static const _pageIdKey = 'p07_process_page_id';
  static const _baselineKey = 'p07_process_baseline';
  static const _candidateKey = 'p07_process_candidate';
  static const _phaseKey = 'p07_process_phase';
  static const _baseline = '# P07 durable baseline\n\\nP07_BASELINE_MARKER_V1';
  static const _candidate =
      '# P07 candidate\\n\\nP07_CANDIDATE_MARKER_V1\\nالعربية + English + 🙂';

  final _repository = NotesRepository();
  bool _busy = false;
  String _status = 'INITIALIZING';
  String? _pageId;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _repository.initialize();
      final prefs = await SharedPreferences.getInstance();
      var pageId = prefs.getString(_pageIdKey);
      NotePage? page;
      if (pageId != null) page = await _repository.getPageById(pageId);
      if (page == null) {
        page = await _repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'P07 Process Boundary QA',
          contentMd: _baseline,
        );
        pageId = page.id;
        await prefs.setString(_pageIdKey, pageId);
        await prefs.setString(_baselineKey, _baseline);
        await prefs.setString(_phaseKey, 'idle');
      }
      _pageId = pageId;
      await _verifyInterruptedScenario(prefs, page);
      if (!mounted) return;
      setState(() {
        if (!_status.contains('RECOVERY_')) _status = 'READY';
      });
    } catch (error) {
      if (mounted) setState(() => _status = 'INITIALIZATION_FAIL: $error');
    }
  }

  Future<void> _verifyInterruptedScenario(
    SharedPreferences prefs,
    NotePage page,
  ) async {
    final phase = prefs.getString(_phaseKey) ?? 'idle';
    if (!phase.endsWith('_waiting')) return;
    final isPreCommit = phase.startsWith('pre_');
    final expected = isPreCommit
        ? prefs.getString(_baselineKey)
        : prefs.getString(_candidateKey);
    final db = await LocalUserDB.instance.database;
    final integrityRows = await db.rawQuery('PRAGMA integrity_check');
    final integrity = integrityRows.isEmpty
        ? ''
        : integrityRows.first.values.first.toString().toLowerCase();
    final passed =
        expected != null && page.contentMd == expected && integrity == 'ok';
    final label = switch (phase) {
      'pre_force_waiting' => 'FORCE_STOP_BEFORE_COMMIT',
      'post_force_waiting' => 'FORCE_STOP_AFTER_COMMIT',
      'pre_crash_waiting' => 'CRASH_BEFORE_COMMIT',
      'post_crash_waiting' => 'CRASH_AFTER_COMMIT',
      _ => 'UNKNOWN_RECOVERY',
    };
    final resultKey = switch (phase) {
      'pre_force_waiting' => 'force_stop_before_commit',
      'post_force_waiting' => 'force_stop_after_commit',
      'pre_crash_waiting' => 'process_crash_before_commit',
      'post_crash_waiting' => 'process_crash_after_commit',
      _ => 'unknown',
    };
    await prefs.setString('p07_result_$resultKey', passed ? 'PASS' : 'FAIL');
    await prefs.setString(_phaseKey, passed ? 'verified' : 'failed');
    if (mounted) {
      setState(
        () => _status = passed
            ? '${label}_RECOVERY_PASS'
            : '${label}_RECOVERY_FAIL',
      );
    }
  }

  Future<void> _prepareBaseline() async {
    if (_busy || _pageId == null) return;
    setState(() {
      _busy = true;
      _status = 'PREPARING_BASELINE';
    });
    try {
      final page = await _repository.getPageById(_pageId!);
      if (page == null) throw StateError('QA note disappeared.');
      final saved = await _repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: _baseline,
        expectedContentVersion: page.contentVersion,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_baselineKey, _baseline);
      await prefs.setString(_candidateKey, _candidate);
      await prefs.setString(_phaseKey, 'idle');
      if (mounted)
        setState(
          () => _status = saved.contentMd == _baseline
              ? 'BASELINE_READY'
              : 'BASELINE_FAIL',
        );
    } catch (error) {
      if (mounted) setState(() => _status = 'BASELINE_FAIL: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runBoundary(String scenario) async {
    if (_busy || _pageId == null) return;
    setState(() {
      _busy = true;
      _status = 'STARTING_$scenario';
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final page = await _repository.getPageById(_pageId!);
      if (page == null || page.contentMd != _baseline) {
        throw StateError('Prepare the baseline before each destructive test.');
      }
      await prefs.setString(_candidateKey, _candidate);
      await prefs.setString(_phaseKey, 'armed');

      Future<void> pauseForController(String phase, String status) async {
        await prefs.setString(_phaseKey, phase);
        if (mounted) setState(() => _status = status);
        // Instrumentation force-stops the app while this transaction is held open.
        await Completer<void>().future;
      }

      Future<void> crashProcess(String phase, String status) async {
        await prefs.setString(_phaseKey, phase);
        if (mounted) setState(() => _status = status);
        await _channel.invokeMethod<bool>('killProcessForP07Qa');
        throw StateError('The process-kill command unexpectedly returned.');
      }

      final beforeHook = switch (scenario) {
        'force_before' => () => pauseForController(
          'pre_force_waiting',
          'PRE_COMMIT_WAITING',
        ),
        'crash_before' => () => crashProcess(
          'pre_crash_waiting',
          'CRASH_BEFORE_COMMIT_READY',
        ),
        _ => null,
      };
      final afterHook = switch (scenario) {
        'force_after' => () => pauseForController(
          'post_force_waiting',
          'POST_COMMIT_WAITING',
        ),
        'crash_after' => () => crashProcess(
          'post_crash_waiting',
          'CRASH_AFTER_COMMIT_READY',
        ),
        _ => null,
      };
      final repository = NotesRepository(
        beforeMarkdownCommitForTesting: beforeHook,
        afterMarkdownCommitForTesting: afterHook,
      );
      await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: _candidate,
        expectedContentVersion: page.contentVersion,
      );
      if (mounted)
        setState(() {
          _status = 'SCENARIO_RETURNED_WITHOUT_PROCESS_TERMINATION';
          _busy = false;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          _status = 'SCENARIO_FAIL: $error';
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('P07 Process Crash QA')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'حزمة QA مستقلة. متحكّم Android ينفّذ Force Stop، واختبار Crash ينهي عملية التطبيق فعلياً من Android.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        SelectableText(
          _status,
          key: const ValueKey('p07-process-status'),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _prepareBaseline,
          child: const Text('تهيئة سجل الاختبار'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _runBoundary('force_before'),
          child: const Text('Force Stop قبل Commit'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _runBoundary('force_after'),
          child: const Text('Force Stop بعد Commit'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _runBoundary('crash_before'),
          child: const Text('Crash قبل Commit'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _runBoundary('crash_after'),
          child: const Text('Crash بعد Commit'),
        ),
      ],
    ),
  );
}
