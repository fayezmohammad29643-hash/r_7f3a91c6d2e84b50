import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';

/// Bounded, privacy-safe frame and editor timing capture for Markdown notes.
///
/// The recorder stores frame samples and structural counters only. It never
/// receives note text, titles, file paths, or database identifiers.
class NoteMarkdownPerformanceRecorder {
  NoteMarkdownPerformanceRecorder({
    Future<Directory> Function()? temporaryDirectoryProvider,
  }) : _temporaryDirectoryProvider =
           temporaryDirectoryProvider ?? getTemporaryDirectory;

  static const int reference60HzBudgetMicros = 16667;
  static const int reference30HzBudgetMicros = 33334;
  static const int severeFrameBudgetMicros = 50000;
  static const int _maxFrameSamples = 12000;
  static const int _maxDocumentUpdateSamples = 2000;

  final Future<Directory> Function() _temporaryDirectoryProvider;
  final List<_MarkdownFrameSample> _frames = <_MarkdownFrameSample>[];
  final List<_MarkdownDocumentUpdateSample> _documentUpdates =
      <_MarkdownDocumentUpdateSample>[];

  bool _isRecording = false;
  DateTime? _startedAt;
  Stopwatch? _stopwatch;
  Map<String, Object?> _environment = const <String, Object?>{};
  Map<String, Object?> _initialEditorMetrics = const <String, Object?>{};
  Map<String, Object?> _latestEditorMetrics = const <String, Object?>{};
  int _droppedFrameSamples = 0;
  int _droppedDocumentUpdateSamples = 0;

  bool get isRecording => _isRecording;

  void start({
    required Map<String, Object?> environment,
    required Map<String, Object?> initialEditorMetrics,
  }) {
    if (_isRecording) return;

    _frames.clear();
    _documentUpdates.clear();
    _droppedFrameSamples = 0;
    _droppedDocumentUpdateSamples = 0;
    _environment = Map<String, Object?>.unmodifiable(environment);
    _initialEditorMetrics = Map<String, Object?>.unmodifiable(
      initialEditorMetrics,
    );
    _latestEditorMetrics = _initialEditorMetrics;
    _startedAt = DateTime.now().toUtc();
    _stopwatch = Stopwatch()..start();
    _isRecording = true;
    SchedulerBinding.instance.addTimingsCallback(_handleFrameTimings);
  }

  /// Stores a content-free structural snapshot.
  void recordEditorSnapshot(Map<String, Object?> metrics) {
    if (!_isRecording) return;
    _latestEditorMetrics = Map<String, Object?>.unmodifiable(metrics);
  }

  /// Measures the synchronous document-controller transaction. This is not
  /// a parser-only measurement.
  void recordDocumentUpdate({
    required int durationMicros,
    required String origin,
    required Map<String, Object?> lightweightEditorMetrics,
    Map<String, Object?> stageTimings = const <String, Object?>{},
  }) {
    if (!_isRecording) return;
    if (_documentUpdates.length >= _maxDocumentUpdateSamples) {
      _droppedDocumentUpdateSamples++;
    } else {
      _documentUpdates.add(
        _MarkdownDocumentUpdateSample(
          durationMicros: durationMicros < 0 ? 0 : durationMicros,
          origin: origin,
          stageTimings: Map<String, Object?>.unmodifiable(stageTimings),
        ),
      );
    }
    recordEditorSnapshot(lightweightEditorMetrics);
  }

  void _handleFrameTimings(List<ui.FrameTiming> timings) {
    if (!_isRecording) return;
    for (final timing in timings) {
      _recordFrame(
        totalMicros: timing.totalSpan.inMicroseconds,
        buildMicros: timing.buildDuration.inMicroseconds,
        rasterMicros: timing.rasterDuration.inMicroseconds,
      );
    }
  }

  void _recordFrame({
    required int totalMicros,
    required int buildMicros,
    required int rasterMicros,
  }) {
    if (_frames.length >= _maxFrameSamples) {
      _droppedFrameSamples++;
      return;
    }
    _frames.add(
      _MarkdownFrameSample(
        totalMicros: totalMicros,
        buildMicros: buildMicros,
        rasterMicros: rasterMicros,
      ),
    );
  }

  @visibleForTesting
  void recordFrameSampleForTesting({
    required int totalMicros,
    required int buildMicros,
    required int rasterMicros,
  }) {
    if (!_isRecording) return;
    _recordFrame(
      totalMicros: totalMicros,
      buildMicros: buildMicros,
      rasterMicros: rasterMicros,
    );
  }

  Future<File> stopAndExport({
    required Map<String, Object?> finalEditorMetrics,
    String stopReason = 'user',
  }) async {
    if (!_isRecording) {
      throw StateError('No Markdown performance capture is active.');
    }

    _isRecording = false;
    SchedulerBinding.instance.removeTimingsCallback(_handleFrameTimings);
    _stopwatch?.stop();
    _latestEditorMetrics = Map<String, Object?>.unmodifiable(
      finalEditorMetrics,
    );

    final report = _buildReport(stopReason: stopReason);
    final directory = await _temporaryDirectoryProvider();
    await directory.create(recursive: true);
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '')
        .replaceAll('-', '')
        .replaceAll('.', '');
    final file = File(
      '${directory.path}${Platform.pathSeparator}'
      'markdown-editor-profile-$stamp.json',
    );
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      encoding: utf8,
      flush: true,
    );
    return file;
  }

  /// Stops collection without exporting when the editor is disposed.
  void cancel() {
    if (_isRecording) {
      SchedulerBinding.instance.removeTimingsCallback(_handleFrameTimings);
    }
    _isRecording = false;
    _stopwatch?.stop();
  }

  Map<String, Object?> _buildReport({required String stopReason}) {
    final totalFrames = _frames.map((sample) => sample.totalMicros).toList();
    final buildFrames = _frames.map((sample) => sample.buildMicros).toList();
    final rasterFrames = _frames.map((sample) => sample.rasterMicros).toList();
    final documentUpdates = _documentUpdates
        .map((sample) => sample.durationMicros)
        .toList();
    final over60Hz = _frames
        .where((sample) => sample.totalMicros > reference60HzBudgetMicros)
        .length;
    final over30Hz = _frames
        .where((sample) => sample.totalMicros > reference30HzBudgetMicros)
        .length;
    final over50ms = _frames
        .where((sample) => sample.totalMicros > severeFrameBudgetMicros)
        .length;

    final originCounts = <String, int>{};
    for (final sample in _documentUpdates) {
      originCounts.update(
        sample.origin,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }

    final worstFrames = List<_MarkdownFrameSample>.of(_frames)
      ..sort((left, right) => right.totalMicros.compareTo(left.totalMicros));

    return <String, Object?>{
      'schema_version': 1,
      'capture': <String, Object?>{
        'started_at_utc': _startedAt?.toIso8601String(),
        'ended_at_utc': DateTime.now().toUtc().toIso8601String(),
        'duration_ms': _stopwatch?.elapsedMilliseconds ?? 0,
        'stop_reason': stopReason,
      },
      'environment': _environment,
      'editor': <String, Object?>{
        'initial': _initialEditorMetrics,
        'final': _latestEditorMetrics,
      },
      'frames': <String, Object?>{
        'sample_count': _frames.length,
        'dropped_sample_count': _droppedFrameSamples,
        'reference_budgets_us': <String, int>{
          '60hz': reference60HzBudgetMicros,
          '30hz': reference30HzBudgetMicros,
          'severe': severeFrameBudgetMicros,
        },
        'over_16_67ms_count': over60Hz,
        'over_33_33ms_count': over30Hz,
        'over_50ms_count': over50ms,
        'over_16_67ms_percent': _percentage(over60Hz, _frames.length),
        'total_span_us': _distribution(totalFrames),
        'ui_build_us': _distribution(buildFrames),
        'raster_us': _distribution(rasterFrames),
        'slowest_frames': worstFrames
            .take(20)
            .map((sample) => sample.toJson())
            .toList(growable: false),
      },
      'text_input_updates': <String, Object?>{
        'sample_count': _documentUpdates.length,
        'dropped_sample_count': _droppedDocumentUpdateSamples,
        'transaction_duration_us': _distribution(documentUpdates),
        'count_by_origin': originCounts,
        'stage_timings': _stageTimingSummary(),
      },
      'privacy': <String, Object?>{
        'note_content_included': false,
        'note_title_included': false,
        'attachment_paths_included': false,
        'database_identifiers_included': false,
        'description':
            'Only timing samples and structural counters are included.',
      },
      'interpretation': <String, Object?>{
        'frame_budget_is_reference_only': true,
        'reference_note': '16.67 ms is a 60 Hz reference, not a detected device refresh rate.',
        'limits': <String>[
          'FrameTiming reports Flutter frame build/raster timing, not TextPainter-only CPU time.',
          'This capture does not measure total process or GPU memory.',
          'Text input transaction timing includes controller work and is not parser-only timing.',
          'A single capture is a device baseline, not a performance acceptance gate.',
        ],
      },
    };
  }

  Map<String, Object?> _stageTimingSummary() {
    final keys = <String>{
      for (final sample in _documentUpdates) ...sample.stageTimings.keys,
    };
    final result = <String, Object?>{};
    for (final key in keys) {
      final values = <int>[];
      for (final sample in _documentUpdates) {
        final value = sample.stageTimings[key];
        if (value is num) values.add(value.round());
      }
      if (values.isNotEmpty) result[key] = _distribution(values);
    }
    return result;
  }

  static double _percentage(int count, int total) {
    if (total == 0) return 0;
    return double.parse((count * 100 / total).toStringAsFixed(2));
  }

  static Map<String, Object?> _distribution(List<int> values) {
    if (values.isEmpty) {
      return <String, Object?>{
        'sample_count': 0,
        'min_us': null,
        'p50_us': null,
        'p95_us': null,
        'max_us': null,
        'mean_us': null,
      };
    }

    final sorted = List<int>.of(values)..sort();
    int percentile(double fraction) {
      final index = ((sorted.length * fraction).ceil() - 1)
          .clamp(0, sorted.length - 1)
          .toInt();
      return sorted[index];
    }

    final total = sorted.fold<int>(0, (sum, value) => sum + value);
    return <String, Object?>{
      'sample_count': sorted.length,
      'min_us': sorted.first,
      'p50_us': percentile(.50),
      'p95_us': percentile(.95),
      'max_us': sorted.last,
      'mean_us': (total / sorted.length).round(),
    };
  }
}

class _MarkdownFrameSample {
  const _MarkdownFrameSample({
    required this.totalMicros,
    required this.buildMicros,
    required this.rasterMicros,
  });

  final int totalMicros;
  final int buildMicros;
  final int rasterMicros;

  Map<String, int> toJson() => <String, int>{
    'total_span_us': totalMicros,
    'ui_build_us': buildMicros,
    'raster_us': rasterMicros,
  };
}

class _MarkdownDocumentUpdateSample {
  const _MarkdownDocumentUpdateSample({
    required this.durationMicros,
    required this.origin,
    required this.stageTimings,
  });

  final int durationMicros;
  final String origin;
  final Map<String, Object?> stageTimings;
}
