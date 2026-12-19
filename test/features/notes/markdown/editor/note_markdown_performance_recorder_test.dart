import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/services/note_markdown_performance_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temporaryDirectory;
  late NoteMarkdownPerformanceRecorder recorder;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'markdown-profile-test-',
    );
    recorder = NoteMarkdownPerformanceRecorder(
      temporaryDirectoryProvider: () async => temporaryDirectory,
    );
  });

  tearDown(() async {
    recorder.cancel();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('exports frame and editor metrics without note content', () async {
    recorder.start(
      environment: const {
        'platform': 'android',
        'build_mode': 'profile',
        'logical_width': 360,
      },
      initialEditorMetrics: const {
        'source_utf16_units': 34343,
        'top_level_blocks': 608,
      },
    );

    recorder.recordFrameSampleForTesting(
      totalMicros: 10000,
      buildMicros: 3000,
      rasterMicros: 4000,
    );
    recorder.recordFrameSampleForTesting(
      totalMicros: 20000,
      buildMicros: 8000,
      rasterMicros: 7000,
    );
    recorder.recordFrameSampleForTesting(
      totalMicros: 40000,
      buildMicros: 15000,
      rasterMicros: 18000,
    );
    recorder.recordDocumentUpdate(
      durationMicros: 1200,
      origin: 'typing',
      lightweightEditorMetrics: const {
        'source_utf16_units': 34344,
        'document_revision': 1,
      },
      stageTimings: const {
        'grapheme_diff_us': 120,
        'parse_pipeline_us': 900,
        'semantic_parser_us': 500,
        'parse_path': 'full',
      },
    );
    recorder.recordDocumentUpdate(
      durationMicros: 4200,
      origin: 'paste',
      lightweightEditorMetrics: const {
        'source_utf16_units': 34350,
        'document_revision': 2,
      },
    );

    final file = await recorder.stopAndExport(
      finalEditorMetrics: const {
        'source_utf16_units': 34350,
        'top_level_blocks': 609,
        'render_object_count': 120,
        'render_editable_count': 1,
      },
    );
    final rawReport = await file.readAsString();
    final report = jsonDecode(rawReport) as Map<String, dynamic>;
    final frames = report['frames'] as Map<String, dynamic>;
    final textUpdates = report['text_input_updates'] as Map<String, dynamic>;
    final latency =
        textUpdates['transaction_duration_us'] as Map<String, dynamic>;
    final stageTimings =
        textUpdates['stage_timings'] as Map<String, dynamic>;
    final privacy = report['privacy'] as Map<String, dynamic>;

    expect(report['schema_version'], 1);
    expect(recorder.isRecording, isFalse);
    expect(frames['sample_count'], 3);
    expect(frames['over_16_67ms_count'], 2);
    expect(frames['over_33_33ms_count'], 1);
    expect(frames['over_50ms_count'], 0);
    expect((frames['total_span_us'] as Map<String, dynamic>)['p95_us'], 40000);
    expect(textUpdates['sample_count'], 2);
    expect(
      (stageTimings['grapheme_diff_us'] as Map<String, dynamic>)['p50_us'],
      120,
    );
    expect(
      (stageTimings['parse_pipeline_us'] as Map<String, dynamic>)['p95_us'],
      900,
    );
    expect(latency['p50_us'], 1200);
    expect(latency['p95_us'], 4200);
    expect(privacy['note_content_included'], isFalse);
    expect(report['editor']['final']['render_object_count'], 120);
    expect(await file.exists(), isTrue);
    expect(rawReport, isNot(contains('private note body')));
  });

  test('does not export an empty or already stopped capture', () async {
    recorder.start(
      environment: const {'platform': 'android'},
      initialEditorMetrics: const {'source_utf16_units': 0},
    );
    final file = await recorder.stopAndExport(
      finalEditorMetrics: const {'source_utf16_units': 0},
    );
    final report =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;

    expect((report['frames'] as Map<String, dynamic>)['sample_count'], 0);
    expect(
      () => recorder.stopAndExport(
        finalEditorMetrics: const {'source_utf16_units': 0},
      ),
      throwsStateError,
    );
  });

  test('clamps invalid negative transaction durations to zero', () async {
    recorder.start(
      environment: const {'platform': 'android'},
      initialEditorMetrics: const {'source_utf16_units': 1},
    );
    recorder.recordDocumentUpdate(
      durationMicros: -25,
      origin: 'typing',
      lightweightEditorMetrics: const {'source_utf16_units': 1},
    );

    final file = await recorder.stopAndExport(
      finalEditorMetrics: const {'source_utf16_units': 1},
    );
    final report =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final updates = report['text_input_updates'] as Map<String, dynamic>;
    final distribution =
        updates['transaction_duration_us'] as Map<String, dynamic>;

    expect(distribution['min_us'], 0);
    expect(distribution['p50_us'], 0);
    expect(distribution['max_us'], 0);
  });
}
