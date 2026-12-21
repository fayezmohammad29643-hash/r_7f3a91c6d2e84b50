import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';

import '../test/performance/notes_editor_baseline_fixtures.dart';
import '../test/performance/notes_editor_baseline_metrics.dart';

const _warmupOpenCount = 3;
const _measuredOpenCount = 20;
const _editSamplesPerPosition = 20;
const _frameTimeout = Duration(seconds: 8);
const _fieldKey = ValueKey<String>('note-markdown-content-field');

final IntegrationTestWidgetsFlutterBinding _binding =
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();

void main() {
  testWidgets(
    'captures the existing TextField editor performance baseline',
    (tester) async {
      expect(
        kProfileMode,
        isTrue,
        reason: 'Run this harness with flutter drive --profile.',
      );

      final databasePath = path.join(
        await getDatabasesPath(),
        'observant_textfield_baseline_${DateTime.now().microsecondsSinceEpoch}.db',
      );
      await databaseFactory.deleteDatabase(databasePath);
      final database = await openDatabase(
        databasePath,
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
      );
      final frameTimings = _FrameTimingCollector();
      frameTimings.start();

      try {
        await NotesSchema.create(database);
        final seedRepository = _BaselineNotesRepository(database);
        await seedRepository.initialize();

        final now = DateTime.utc(2026, 12, 21);
        final category = NoteCategory(
          id: NoteCategory.defaultJournalId,
          name: NoteCategory.defaultJournalName,
          createdAt: now,
          updatedAt: now,
        );

        final fixtureReports = <Map<String, Object?>>[];
        for (final fixture in notesEditorBaselineFixtures) {
          final page = NotePage(
            id: 'textfield-baseline-${fixture.id}',
            categoryId: category.id,
            title: 'Baseline ${fixture.label}',
            summary: 'Fixed P02.3 performance fixture',
            contentMd: fixture.markdown,
            contentVersion: 1,
            createdAt: now,
            updatedAt: now,
          );
          await database.insert('note_pages', page.toMap());

          final firstOpen = await _openEditor(
            tester,
            frameTimings,
            category: category,
            page: page,
            database: database,
          );
          await _closeEditor(tester, frameTimings);

          for (var warmup = 0; warmup < _warmupOpenCount; warmup++) {
            await _openEditor(
              tester,
              frameTimings,
              category: category,
              page: page,
              database: database,
            );
            await _closeEditor(tester, frameTimings);
          }

          final openSamples = <_OpenSample>[];
          for (var sample = 0; sample < _measuredOpenCount; sample++) {
            openSamples.add(
              await _openEditor(
                tester,
                frameTimings,
                category: category,
                page: page,
                database: database,
              ),
            );
            if (sample < _measuredOpenCount - 1) {
              await _closeEditor(tester, frameTimings);
            }
          }

          final editSamples = await _measureControllerEdits(
            tester,
            frameTimings,
            fixture.markdown,
          );

          // The edit harness suppresses database writes, but it uses the real
          // TextField, TextEditingController, widget rebuild and raster path.
          await Future<void>.delayed(const Duration(milliseconds: 700));
          await frameTimings.pump(tester);
          await _closeEditor(tester, frameTimings);

          fixtureReports.add(
            _buildFixtureReport(
              fixture: fixture,
              firstOpen: firstOpen,
              openSamples: openSamples,
              editSamples: editSamples,
            ),
          );
        }

        final view = WidgetsBinding.instance.platformDispatcher.views.first;
        final report = <String, Object?>{
          'schema_version': 1,
          'benchmark': 'observant_textfield_p02_3',
          'editor': 'NoteMarkdownEditorScreen / TextField',
          'build_mode': 'profile',
          'commit': const String.fromEnvironment(
            'OBSERVANT_BENCHMARK_GIT_SHA',
            defaultValue: 'not-supplied',
          ),
          'device': <String, String>{
            'manufacturer': const String.fromEnvironment(
              'OBSERVANT_DEVICE_MANUFACTURER',
              defaultValue: 'not-supplied',
            ),
            'model': const String.fromEnvironment(
              'OBSERVANT_DEVICE_MODEL',
              defaultValue: 'not-supplied',
            ),
            'android_release': const String.fromEnvironment(
              'OBSERVANT_ANDROID_RELEASE',
              defaultValue: 'not-supplied',
            ),
            'android_api': const String.fromEnvironment(
              'OBSERVANT_ANDROID_API',
              defaultValue: 'not-supplied',
            ),
            'keyboard_ime': const String.fromEnvironment(
              'OBSERVANT_DEVICE_IME',
              defaultValue: 'not-supplied',
            ),
            'keyboard_ime_version': const String.fromEnvironment(
              'OBSERVANT_DEVICE_IME_VERSION',
              defaultValue: 'not-supplied',
            ),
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
            'warmup_opens_per_fixture': _warmupOpenCount,
            'measured_warm_opens_per_fixture': _measuredOpenCount,
            'controller_edits_per_position': _editSamplesPerPosition,
            'edit_positions': <String>['start', 'middle', 'end'],
            'open_ready_definition':
                'The keyed TextField and EditableText are mounted with the exact fixture source, and the frame that exposes them has completed rasterization.',
            'edit_latency_definition':
                'Stopwatch from a TextEditingController value change to the next reported Flutter FrameTiming callback. This is a controller-to-raster response proxy, not a physical keyboard/IME end-to-end latency.',
            'frame_timing_source':
                'WidgetsBinding.addTimingsCallback: FrameTiming.buildDuration and rasterDuration.',
            'memory_source':
                'ProcessInfo.currentRss for the app process; not Android renderer PSS.',
            'database':
                'A real temporary SQLite file, NotesSchema and NotesRepository initialization/page lookup. saveMarkdownContent is overridden in-memory during edit probes to isolate UI from repository write latency.',
            'excluded':
                'Notes list navigation transition, physical soft-keyboard latency, keyboard composition, user typing cadence, and widget/render-object counts.',
          },
          'process_rss_bytes': _tryCurrentRss(),
          'fixtures': fixtureReports,
        };

        _binding.reportData['observant_textfield_baseline'] = report;
        // One machine-readable line; it deliberately contains fixture
        // metadata and measurements only, never note body text.
        // ignore: avoid_print
        print('OBSERVANT_TEXTFIELD_BASELINE_JSON=${jsonEncode(report)}');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        frameTimings.stop();
        await database.close();
        await databaseFactory.deleteDatabase(databasePath);
      }
    },
  );
}

Future<_OpenSample> _openEditor(
  WidgetTester tester,
  _FrameTimingCollector frames, {
  required NoteCategory category,
  required NotePage page,
  required Database database,
}) async {
  await frames.prepareForNextSample();
  final rssBefore = _tryCurrentRss();
  final stopwatch = Stopwatch()..start();
  final firstFrame = frames.nextFrame();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: NoteMarkdownEditorScreen(
        category: category,
        page: page,
        repository: _BaselineNotesRepository(database),
      ),
    ),
  );

  var readyFrame = await firstFrame;
  final editorFinder = find.byKey(_fieldKey);
  var attempts = 0;
  while (!_editorReady(tester, editorFinder, page.contentMd)) {
    if (attempts++ >= 180) {
      throw TestFailure(
        'TextField did not become ready for fixture ${page.id}.',
      );
    }
    await frames.prepareForNextSample();
    readyFrame = await frames.pump(tester);
  }

  stopwatch.stop();
  final rssAfter = _tryCurrentRss();
  return _OpenSample(
    openMicroseconds: stopwatch.elapsedMicroseconds,
    buildMicroseconds: readyFrame.buildDuration.inMicroseconds,
    rasterMicroseconds: readyFrame.rasterDuration.inMicroseconds,
    rssBeforeBytes: rssBefore,
    rssAfterBytes: rssAfter,
  );
}

bool _editorReady(
  WidgetTester tester,
  Finder finder,
  String expectedMarkdown,
) {
  if (finder.evaluate().isEmpty) return false;
  final textField = tester.widget<TextField>(finder);
  return textField.controller?.text == expectedMarkdown &&
      find.descendant(of: finder, matching: find.byType(EditableText))
          .evaluate()
          .isNotEmpty;
}

Future<List<_EditSample>> _measureControllerEdits(
  WidgetTester tester,
  _FrameTimingCollector frames,
  String markdown,
) async {
  final finder = find.byKey(_fieldKey);
  final field = tester.widget<TextField>(finder);
  final controller = field.controller!;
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
      final changedText = originalValue.text.replaceRange(offset, offset, 'x');
      final changedValue = TextEditingValue(
        text: changedText,
        selection: TextSelection.collapsed(offset: offset + 1),
      );
      final stopwatch = Stopwatch()..start();
      controller.value = changedValue;
      final frame = await frames.pump(tester);
      stopwatch.stop();

      results.add(
        _EditSample(
          position: entry.key,
          latencyMicroseconds: stopwatch.elapsedMicroseconds,
          buildMicroseconds: frame.buildDuration.inMicroseconds,
          rasterMicroseconds: frame.rasterDuration.inMicroseconds,
        ),
      );

      controller.value = originalValue;
      await frames.prepareForNextSample();
      await frames.pump(tester);
    }
  }

  if (controller.text != markdown) {
    throw TestFailure('Edit probe did not restore the original fixture.');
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

  List<int> values(Iterable<int> Function(_OpenSample) selector) =>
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
      values((sample) => sample.openMicroseconds),
    ),
    'warm_open_ready_frame_build': summarizeMicroseconds(
      values((sample) => sample.buildMicroseconds),
    ),
    'warm_open_ready_frame_raster': summarizeMicroseconds(
      values((sample) => sample.rasterMicroseconds),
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

Future<void> _closeEditor(
  WidgetTester tester,
  _FrameTimingCollector frames,
) async {
  await frames.prepareForNextSample();
  final nextFrame = frames.nextFrame();
  await tester.pumpWidget(const SizedBox.shrink());
  await nextFrame;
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
      await waiter.future.timeout(_frameTimeout);
      _waiting = null;
    }
    if (_reported.isEmpty) {
      throw TestFailure('Flutter did not report a FrameTiming sample.');
    }
    return _reported.removeFirst();
  }

  /// Wait for old raster callbacks to settle, then discard their samples.
  /// This keeps one controller mutation paired with the next explicitly
  /// scheduled frame instead of consuming a stale queued frame.
  /// Let previous raster callbacks drain before beginning a new sample. The
  /// wait is outside each measured interval and prevents a late callback from
  /// being attributed to the next controller mutation.
  Future<void> prepareForNextSample() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _reported.clear();
  }

  Future<FrameTiming> pump(WidgetTester tester) async {
    final next = nextFrame();
    await tester.pump();
    return next;
  }

  void stop() {
    if (!_started) return;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    _started = false;
  }
}

class _BaselineNotesRepository extends NotesRepository {
  _BaselineNotesRepository(Database database) : super(database: database);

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
