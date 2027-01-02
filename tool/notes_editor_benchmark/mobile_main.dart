import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';

import '../../test/performance/notes_editor_baseline_fixtures.dart';
import '../../test/performance/notes_editor_baseline_metrics.dart';

const _warmupOpenCount = 3;
const _measuredOpenCount = 20;
const _editSamplesPerPosition = 20;
const _frameTimeout = Duration(seconds: 15);
const _referenceModel = 'RMX3231';
const _referenceAndroidRelease = '11';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const _MobileBaselineApp());
}

class _MobileBaselineApp extends StatelessWidget {
  const _MobileBaselineApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Observant P02.3 Baseline',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF355C7D)),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: _MobileBaselineHome(),
      ),
    );
  }
}

class _MobileBaselineHome extends StatefulWidget {
  const _MobileBaselineHome();

  @override
  State<_MobileBaselineHome> createState() => _MobileBaselineHomeState();
}

class _MobileBaselineHomeState extends State<_MobileBaselineHome> {
  final _modelController = TextEditingController(
    text: 'RMX3231 (realme C11 2021)',
  );
  final _androidController = TextEditingController(text: '11');
  final _keyboardController = TextEditingController(text: 'Microsoft Keyboard');

  final List<Map<String, dynamic>> _records = <Map<String, dynamic>>[];
  File? _reportFile;
  bool _loadingHistory = true;
  bool _running = false;
  bool _requiresRestart = false;
  double _progress = 0;
  String _status = 'جارٍ تجهيز سجل القياس...';
  String? _error;

  int get _nextRunNumber => _records.length + 1;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _modelController.dispose();
    _androidController.dispose();
    _keyboardController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File(
        path.join(directory.path, 'p02_3_textfield_baseline.jsonl'),
      );
      if (await file.exists()) {
        final lines = await file.readAsLines();
        for (final line in lines.where((value) => value.trim().isNotEmpty)) {
          try {
            final decoded = jsonDecode(line);
            if (decoded is Map<String, dynamic>) _records.add(decoded);
          } on FormatException {
            // Keep valid previous runs if a final partial line exists.
          }
        }
        if (_records.isNotEmpty) {
          final device = _records.last['device'];
          if (device is Map) {
            _modelController.text =
                device['model']?.toString() ?? _modelController.text;
            _androidController.text =
                device['android_release']?.toString() ??
                _androidController.text;
            _keyboardController.text =
                device['keyboard_ime']?.toString() ?? _keyboardController.text;
          }
        }
      }
      _reportFile = file;
      if (_records.length >= 3) {
        _status = 'اكتملت التشغيلات الثلاثة. شارك ملف JSONL لإرسال النتائج.';
      } else if (_records.isNotEmpty) {
        _status =
            'تم حفظ ' +
            _records.length.toString() +
            ' من 3 تشغيلات. أغلق التطبيق وافتحه من جديد قبل التشغيل التالي.';
      } else {
        _status = 'جاهز. ابدأ التشغيل الأول على جهاز P01 المرجعي.';
      }
    } catch (error) {
      _error = 'تعذر قراءة سجل القياس السابق: ' + error.toString();
      _status = 'تعذر تجهيز سجل القياس.';
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _runBaseline() async {
    if (_running || _loadingHistory || _nextRunNumber > 3) return;

    final model = _modelController.text.trim();
    final androidRelease = _androidController.text.trim();
    final keyboard = _keyboardController.text.trim();
    if (!model.toUpperCase().contains(_referenceModel) ||
        androidRelease != _referenceAndroidRelease) {
      setState(() {
        _error =
            'هذا القياس مخصص لجهاز P01: realme RMX3231 بنظام Android 11. '
            'صحح بيانات الجهاز قبل البدء، ولا تخلط نتائج جهاز آخر مع خط الأساس.';
      });
      return;
    }
    if (keyboard.isEmpty) {
      setState(() {
        _error = 'أدخل اسم لوحة المفاتيح الحالية قبل بدء القياس.';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _running = true;
      _requiresRestart = false;
      _progress = 0;
      _error = null;
      _status = 'تهيئة قاعدة SQLite المؤقتة...';
    });

    Database? openedDatabase;
    String? databasePath;
    final frames = _FrameTimingCollector()..start();
    try {
      databasePath = path.join(
        await getDatabasesPath(),
        'observant_textfield_baseline_' +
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
      openedDatabase = database;
      await NotesSchema.create(database);

      final repository = _MobileBaselineNotesRepository(database);
      await repository.initialize();

      final now = DateTime.now().toUtc();
      final category = NoteCategory(
        id: NoteCategory.defaultJournalId,
        name: NoteCategory.defaultJournalName,
        createdAt: now,
        updatedAt: now,
      );
      final fixtureReports = <Map<String, Object?>>[];

      for (
        var fixtureIndex = 0;
        fixtureIndex < notesEditorBaselineFixtures.length;
        fixtureIndex++
      ) {
        final fixture = notesEditorBaselineFixtures[fixtureIndex];
        final page = NotePage(
          id: 'textfield-baseline-' + fixture.id,
          categoryId: category.id,
          title: 'Baseline ' + fixture.label,
          summary: 'Fixed P02.3 performance fixture',
          contentMd: fixture.markdown,
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        await database.insert('note_pages', page.toMap());

        _updateProgress(
          fixtureIndex,
          'العينة ' +
              (fixtureIndex + 1).toString() +
              '/4: الفتح الأول (' +
              fixture.id +
              ')',
        );
        final firstOpen = await _openEditor(
          frames: frames,
          category: category,
          page: page,
          repository: repository,
          keepOpen: false,
        );

        for (var warmup = 0; warmup < _warmupOpenCount; warmup++) {
          _updateProgress(
            fixtureIndex,
            'العينة ' +
                (fixtureIndex + 1).toString() +
                '/4: تهيئة ' +
                (warmup + 1).toString() +
                '/' +
                _warmupOpenCount.toString(),
          );
          await _openEditor(
            frames: frames,
            category: category,
            page: page,
            repository: repository,
            keepOpen: false,
          );
        }

        final openSamples = <_OpenSample>[];
        _OpenResult? finalOpen;
        for (var sample = 0; sample < _measuredOpenCount; sample++) {
          _updateProgress(
            fixtureIndex,
            'العينة ' +
                (fixtureIndex + 1).toString() +
                '/4: فتح مقاس ' +
                (sample + 1).toString() +
                '/' +
                _measuredOpenCount.toString(),
          );
          final result = await _openEditor(
            frames: frames,
            category: category,
            page: page,
            repository: repository,
            keepOpen: sample == _measuredOpenCount - 1,
          );
          openSamples.add(result.sample);
          if (sample == _measuredOpenCount - 1) finalOpen = result;
        }

        if (finalOpen == null) {
          throw StateError('The final editor sample did not open.');
        }

        List<_EditSample> editSamples;
        try {
          _updateProgress(
            fixtureIndex,
            'العينة ' +
                (fixtureIndex + 1).toString() +
                '/4: قياس التحرير (60 عينة)',
          );
          editSamples = await _measureControllerEdits(
            frames,
            finalOpen.controller,
            fixture.markdown,
          );
          await Future<void>.delayed(const Duration(milliseconds: 700));
          await frames.prepareForNextSample();
        } finally {
          await _closeEditor(frames, finalOpen.routeCompletion);
        }

        fixtureReports.add(
          _buildFixtureReport(
            fixture: fixture,
            firstOpen: firstOpen.sample,
            openSamples: openSamples,
            editSamples: editSamples,
          ),
        );
        _updateProgress(
          fixtureIndex + 1,
          'اكتملت العينة ' +
              (fixtureIndex + 1).toString() +
              '/4 (' +
              fixture.id +
              ').',
        );
      }

      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final report = <String, Object?>{
        'schema_version': 1,
        'benchmark': 'observant_textfield_p02_3',
        'run_number': _nextRunNumber,
        'run_id': DateTime.now().toUtc().toIso8601String(),
        'captured_at_utc': DateTime.now().toUtc().toIso8601String(),
        'build_mode': 'profile',
        'commit': const String.fromEnvironment(
          'OBSERVANT_BENCHMARK_GIT_SHA',
          defaultValue: 'not-supplied',
        ),
        'device': <String, String>{
          'model': model,
          'android_release': androidRelease,
          'keyboard_ime': keyboard,
          'metadata_source': 'prepopulated_from_p01_and_user_reviewed',
          'os_runtime': Platform.operatingSystemVersion,
          'dart_runtime': Platform.version,
        },
        'display': <String, Object>{
          'physical_width_px': view.physicalSize.width.round(),
          'physical_height_px': view.physicalSize.height.round(),
          'device_pixel_ratio': view.devicePixelRatio,
          'logical_width': view.physicalSize.width / view.devicePixelRatio,
          'logical_height': view.physicalSize.height / view.devicePixelRatio,
        },
        'methodology': <String, Object>{
          'runner': 'standalone on-device Flutter profile application; no ADB/host computer',
          'warmup_opens_per_fixture': _warmupOpenCount,
          'measured_warm_opens_per_fixture': _measuredOpenCount,
          'controller_edits_per_position': _editSamplesPerPosition,
          'edit_positions': <String>['start', 'middle', 'end'],
          'open_ready_definition': 'The actual NoteMarkdownEditorScreen reports its ready TextEditingController after the first visible editor frame; the matching Flutter FrameTiming callback is awaited.',
          'edit_latency_definition': 'Stopwatch from a TextEditingController value change to the next reported Flutter FrameTiming callback. This is a controller-to-frame response proxy, not a physical keyboard/IME end-to-end latency.',
          'frame_timing_source': 'WidgetsBinding.addTimingsCallback: FrameTiming.buildDuration and rasterDuration.',
          'memory_source': 'ProcessInfo.currentRss for the app process; not Android PSS or WebView renderer memory.',
          'database': 'A real temporary SQLite file, NotesSchema, NotesRepository initialization and page lookup. saveMarkdownContent is overridden in-memory during edit probes to isolate UI timing from persistence.',
          'excluded': 'Notes list navigation transition, physical soft-keyboard latency, keyboard composition, user typing cadence, and widget/render-object counts.',
        },
        'process_rss_bytes': _tryCurrentRss(),
        'fixtures': fixtureReports,
      };

      final reportFile = _reportFile;
      if (reportFile == null) {
        throw StateError('The report file path was not initialized.');
      }
      await reportFile.writeAsString(
        jsonEncode(report) + '\n',
        mode: FileMode.append,
        flush: true,
      );

      if (!mounted) return;
      setState(() {
        _records.add(report.cast<String, dynamic>());
        _progress = 1;
        _requiresRestart = _records.length < 3;
        _status = _records.length >= 3
            ? 'اكتملت التشغيلات الثلاثة. شارك ملف JSONL لإرسال النتائج.'
            : 'نجح التشغيل ' +
                  _records.length.toString() +
                  '/3. أغلق التطبيق كلياً ثم افتحه من جديد للتشغيل التالي.';
      });
    } catch (error, stackTrace) {
      debugPrint(
        'P02.3 mobile benchmark failed: ' +
            error.toString() +
            '\n' +
            stackTrace.toString(),
      );
      if (mounted) {
        setState(() {
          _error = 'تعذر إكمال القياس: ' + error.toString();
          _status =
              'لم يُحفظ هذا التشغيل. يمكنك إعادة المحاولة بعد معالجة الخطأ.';
        });
      }
    } finally {
      frames.stop();
      if (openedDatabase != null) {
        try {
          await openedDatabase.close();
          if (databasePath != null) {
            await databaseFactory.deleteDatabase(databasePath);
          }
        } catch (error) {
          debugPrint(
            'Could not remove temporary benchmark database: ' +
                error.toString(),
          );
        }
      }
      if (mounted) setState(() => _running = false);
    }
  }

  void _updateProgress(int completedFixtures, String status) {
    if (!mounted) return;
    setState(() {
      _progress = completedFixtures / notesEditorBaselineFixtures.length;
      _status = status;
    });
  }

  Future<_OpenResult> _openEditor({
    required _FrameTimingCollector frames,
    required NoteCategory category,
    required NotePage page,
    required NotesRepository repository,
    required bool keepOpen,
  }) async {
    await frames.prepareForNextSample();
    final rssBefore = _tryCurrentRss();
    final stopwatch = Stopwatch()..start();
    final readyController = Completer<TextEditingController>();
    final readyFrame = Completer<FrameTiming>();

    final routeCompletion = Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (routeContext, animation, secondaryAnimation) {
          return NoteMarkdownEditorScreen(
            category: category,
            page: page,
            repository: repository,
            onEditorReady: (controller) {
              if (!readyController.isCompleted) {
                readyController.complete(controller);
              }
              if (!readyFrame.isCompleted) {
                frames.discardPending();
                frames.nextFrame().then(
                  (timing) {
                    if (!readyFrame.isCompleted) readyFrame.complete(timing);
                  },
                  onError: (Object error, StackTrace stackTrace) {
                    if (!readyFrame.isCompleted) {
                      readyFrame.completeError(error, stackTrace);
                    }
                  },
                );
              }
            },
          );
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return child;
        },
      ),
    );

    try {
      final controller = await readyController.future.timeout(_frameTimeout);
      final timing = await readyFrame.future.timeout(_frameTimeout);
      stopwatch.stop();
      final sample = _OpenSample(
        openMicroseconds: stopwatch.elapsedMicroseconds,
        buildMicroseconds: timing.buildDuration.inMicroseconds,
        rasterMicroseconds: timing.rasterDuration.inMicroseconds,
        rssBeforeBytes: rssBefore,
        rssAfterBytes: _tryCurrentRss(),
      );
      final result = _OpenResult(
        sample: sample,
        controller: controller,
        routeCompletion: routeCompletion,
      );
      if (!keepOpen) await _closeEditor(frames, routeCompletion);
      return result;
    } catch (_) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
        await routeCompletion;
      }
      rethrow;
    }
  }

  Future<void> _closeEditor(
    _FrameTimingCollector frames,
    Future<void> routeCompletion,
  ) async {
    await frames.prepareForNextSample();
    final nextFrame = frames.nextFrame();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    await routeCompletion;
    await nextFrame;
  }

  Future<List<_EditSample>> _measureControllerEdits(
    _FrameTimingCollector frames,
    TextEditingController controller,
    String markdown,
  ) async {
    final results = <_EditSample>[];
    final positions = <String, int>{
      'start': safeUtf16InsertionOffset(markdown, 0),
      'middle': safeUtf16InsertionOffset(markdown, markdown.length ~/ 2),
      'end': safeUtf16InsertionOffset(markdown, markdown.length),
    };

    for (final entry in positions.entries) {
      for (var sample = 0; sample < _editSamplesPerPosition; sample++) {
        await frames.prepareForNextSample();
        final originalValue = controller.value;
        final offset = safeUtf16InsertionOffset(
          originalValue.text,
          entry.value,
        );
        final changedText = originalValue.text.replaceRange(
          offset,
          offset,
          'x',
        );
        final changedValue = TextEditingValue(
          text: changedText,
          selection: TextSelection.collapsed(offset: offset + 1),
        );
        final nextFrame = frames.nextFrame();
        final stopwatch = Stopwatch()..start();
        controller.value = changedValue;
        final timing = await nextFrame;
        stopwatch.stop();

        results.add(
          _EditSample(
            position: entry.key,
            latencyMicroseconds: stopwatch.elapsedMicroseconds,
            buildMicroseconds: timing.buildDuration.inMicroseconds,
            rasterMicroseconds: timing.rasterDuration.inMicroseconds,
          ),
        );

        final restoreFrame = frames.nextFrame();
        controller.value = originalValue;
        await restoreFrame;
      }
    }

    if (controller.text != markdown) {
      throw StateError(
        'The controller edit probe did not restore the fixture.',
      );
    }
    return results;
  }

  Map<String, Object?> _buildFixtureReport({
    required NotesEditorBaselineFixture fixture,
    required _OpenSample firstOpen,
    required List<_OpenSample> openSamples,
    required List<_EditSample> editSamples,
  }) {
    final startEdits = editSamples
        .where((sample) => sample.position == 'start')
        .toList(growable: false);
    final middleEdits = editSamples
        .where((sample) => sample.position == 'middle')
        .toList(growable: false);
    final endEdits = editSamples
        .where((sample) => sample.position == 'end')
        .toList(growable: false);

    List<int> openValues(int Function(_OpenSample) selector) =>
        openSamples.map(selector).toList(growable: false);
    List<int> editValues(
      List<_EditSample> samples,
      int Function(_EditSample) selector,
    ) => samples.map(selector).toList(growable: false);

    return <String, Object?>{
      'id': fixture.id,
      'label': fixture.label,
      'profile': fixture.profile,
      'sha256': fixture.sha256,
      'utf8_bytes': fixture.utf8Bytes,
      'utf16_code_units': fixture.utf16CodeUnits,
      'lines': fixture.lineCount,
      'first_open_ms': firstOpen.openMicroseconds / 1000.0,
      'warm_open_ms': summarizeMicroseconds(
        openValues((sample) => sample.openMicroseconds),
      ),
      'warm_open_ready_frame_build': summarizeMicroseconds(
        openValues((sample) => sample.buildMicroseconds),
      ),
      'warm_open_ready_frame_raster': summarizeMicroseconds(
        openValues((sample) => sample.rasterMicroseconds),
      ),
      'rss_before_open_bytes': _summarizeNullableBytes(
        openSamples.map((sample) => sample.rssBeforeBytes),
      ),
      'rss_after_ready_bytes': _summarizeNullableBytes(
        openSamples.map((sample) => sample.rssAfterBytes),
      ),
      'rss_delta_bytes': _summarizeNullableBytes(
        openSamples.map((sample) {
          final before = sample.rssBeforeBytes;
          final after = sample.rssAfterBytes;
          return before == null || after == null ? null : after - before;
        }),
      ),
      'controller_change_to_raster_ms': <String, Object>{
        'start': summarizeMicroseconds(
          editValues(startEdits, (sample) => sample.latencyMicroseconds),
        ),
        'middle': summarizeMicroseconds(
          editValues(middleEdits, (sample) => sample.latencyMicroseconds),
        ),
        'end': summarizeMicroseconds(
          editValues(endEdits, (sample) => sample.latencyMicroseconds),
        ),
      },
      'edit_frame_build': <String, Object>{
        'start': summarizeMicroseconds(
          editValues(startEdits, (sample) => sample.buildMicroseconds),
        ),
        'middle': summarizeMicroseconds(
          editValues(middleEdits, (sample) => sample.buildMicroseconds),
        ),
        'end': summarizeMicroseconds(
          editValues(endEdits, (sample) => sample.buildMicroseconds),
        ),
      },
      'edit_frame_raster': <String, Object>{
        'start': summarizeMicroseconds(
          editValues(startEdits, (sample) => sample.rasterMicroseconds),
        ),
        'middle': summarizeMicroseconds(
          editValues(middleEdits, (sample) => sample.rasterMicroseconds),
        ),
        'end': summarizeMicroseconds(
          editValues(endEdits, (sample) => sample.rasterMicroseconds),
        ),
      },
    };
  }

  Map<String, Object?> _summarizeNullableBytes(Iterable<int?> samples) {
    final available = samples.whereType<int>().toList(growable: false);
    if (available.isEmpty) {
      return <String, Object?>{'count': 0, 'unavailable': true};
    }
    return summarizeBytes(available);
  }

  int? _tryCurrentRss() {
    try {
      return ProcessInfo.currentRss;
    } on UnsupportedError {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<void> _shareReport() async {
    final file = _reportFile;
    if (file == null || !await file.exists()) return;
    await Share.shareXFiles([
      XFile(file.path),
    ], text: 'نتائج خط الأساس P02.3 لمحرر TextField (JSONL).');
  }

  @override
  Widget build(BuildContext context) {
    final canStart =
        !_loadingHistory &&
        !_running &&
        !_requiresRestart &&
        _nextRunNumber <= 3;
    return Scaffold(
      appBar: AppBar(title: const Text('قياس أداء محرر الملاحظات')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'P02.3 — خط الأساس على الهاتف',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'هذه أداة قياس مستقلة تعمل على الهاتف نفسه بوضع Profile. '
            'لا تحتاج إلى كمبيوتر أو ADB، ولا تفتح قاعدة بيانات التطبيق الأساسية.',
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    'الجهاز المرجعي المطلوب',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 6),
                  Text('realme C11 2021 — RMX3231 — Android 11'),
                  Text(
                    'تحقق يدوياً من الطراز وإصدار Android ولوحة المفاتيح؛ '
                    'هذه قيم مسبقة من P01 وليست قراءة تلقائية للجهاز.',
                  ),
                  Text('نفّذ ثلاث تشغيلات منفصلة على الهاتف نفسه.'),
                  Text('أغلق التطبيق تماماً بين كل تشغيل والذي يليه.'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _modelController,
            enabled: !_running && _records.isEmpty,
            decoration: const InputDecoration(
              labelText: 'طراز الهاتف',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _androidController,
            enabled: !_running && _records.isEmpty,
            decoration: const InputDecoration(
              labelText: 'إصدار Android',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _keyboardController,
            enabled: !_running && _records.isEmpty,
            decoration: const InputDecoration(
              labelText: 'لوحة المفاتيح الافتراضية (IME)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _loadingHistory
                ? 'جارٍ قراءة سجل التشغيلات...'
                : 'التشغيلات المحفوظة: ' + _records.length.toString() + '/3',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          const SizedBox(height: 8),
          Text(_status),
          if (_running) ...[
            const SizedBox(height: 10),
            const Text(
              'اترك الأداة مفتوحة ولا تنتقل إلى تطبيق آخر أثناء القياس.',
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: canStart ? _runBaseline : null,
            icon: const Icon(Icons.speed),
            label: Text(
              _nextRunNumber <= 3
                  ? 'ابدأ التشغيل ' + _nextRunNumber.toString() + ' من 3'
                  : 'اكتملت التشغيلات',
            ),
          ),
          if (_requiresRestart) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: () => SystemNavigator.pop(),
              icon: const Icon(Icons.exit_to_app),
              label: const Text('إغلاق التطبيق لإعادة التشغيل'),
            ),
          ],
          if (_records.isNotEmpty) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _shareReport,
              icon: const Icon(Icons.share),
              label: const Text('مشاركة ملف النتائج JSONL'),
            ),
          ],
          const SizedBox(height: 18),
          const Text(
            'ما الذي يقيسه الاختبار؟',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'أربع عينات Markdown ثابتة؛ فتح أولي، 3 مرات تهيئة، '
            '20 فتحاً مقاساً، و60 تغييراً للمتحكم لكل عينة. '
            'يسجل p50/p95 وFrameTiming وذاكرة عملية التطبيق.',
          ),
          const SizedBox(height: 6),
          const Text(
            'قياس التحرير آلي عبر TextEditingController، وليس زمن ضغطات '
            'لوحة المفاتيح الفعلية أو IME. تبقى تجربة الكتابة اليدوية منفصلة.',
          ),
        ],
      ),
    );
  }
}

class _OpenResult {
  const _OpenResult({
    required this.sample,
    required this.controller,
    required this.routeCompletion,
  });

  final _OpenSample sample;
  final TextEditingController controller;
  final Future<void> routeCompletion;
}

class _OpenSample {
  const _OpenSample({
    required this.openMicroseconds,
    required this.buildMicroseconds,
    required this.rasterMicroseconds,
    required this.rssBeforeBytes,
    required this.rssAfterBytes,
  });

  final int openMicroseconds;
  final int buildMicroseconds;
  final int rasterMicroseconds;
  final int? rssBeforeBytes;
  final int? rssAfterBytes;
}

class _EditSample {
  const _EditSample({
    required this.position,
    required this.latencyMicroseconds,
    required this.buildMicroseconds,
    required this.rasterMicroseconds,
  });

  final String position;
  final int latencyMicroseconds;
  final int buildMicroseconds;
  final int rasterMicroseconds;
}

class _FrameTimingCollector {
  final Queue<FrameTiming> _reported = Queue<FrameTiming>();
  Completer<void>? _waiting;
  bool _started = false;

  void start() {
    if (_started) return;
    WidgetsBinding.instance.addTimingsCallback(_onTimings);
    _started = true;
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      _reported.addLast(timing);
      if (_waiting != null && !_waiting!.isCompleted) {
        _waiting!.complete();
      }
    }
  }

  Future<FrameTiming> nextFrame() async {
    if (_reported.isEmpty) {
      final waiter = Completer<void>();
      _waiting = waiter;
      try {
        await waiter.future.timeout(_frameTimeout);
      } finally {
        if (identical(_waiting, waiter)) _waiting = null;
      }
    }
    if (_reported.isEmpty) {
      throw StateError('Flutter did not report a FrameTiming sample.');
    }
    return _reported.removeFirst();
  }

  void discardPending() => _reported.clear();

  Future<void> prepareForNextSample() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _reported.clear();
  }

  void stop() {
    if (!_started) return;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    _started = false;
  }
}

class _MobileBaselineNotesRepository extends NotesRepository {
  _MobileBaselineNotesRepository(Database database) : super(database: database);

  final Map<String, NotePage> _pageCache = <String, NotePage>{};

  @override
  Future<NotePage?> getPageById(String pageId) async {
    final page = await super.getPageById(pageId);
    if (page != null) _pageCache[pageId] = page;
    return page;
  }

  @override
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) async {
    final current = _pageCache[pageId] ?? await super.getPageById(pageId);
    if (current == null) throw StateError('Benchmark page not found.');
    if (current.contentVersion != expectedContentVersion) {
      throw StateError('Benchmark content version changed unexpectedly.');
    }
    final updated = current.copyWith(
      contentMd: contentMd,
      contentVersion: contentMd == current.contentMd
          ? current.contentVersion
          : current.contentVersion + 1,
      updatedAt: current.updatedAt,
    );
    _pageCache[pageId] = updated;
    return updated;
  }
}
