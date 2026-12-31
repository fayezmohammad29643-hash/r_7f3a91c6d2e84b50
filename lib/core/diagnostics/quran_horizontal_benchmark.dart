import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const bool quranHorizontalBenchmarkEnabled = bool.fromEnvironment('OBSERVANT_ENABLE_QURAN_HORIZONTAL_BENCHMARK');

class QuranHorizontalBenchmark {
  QuranHorizontalBenchmark._();
  static final instance = QuranHorizontalBenchmark._();
  static const requiredPageChanges = 12;
  static const maximumRuns = 3;
  final _frames = <FrameTiming>[];
  final _pageChanges = <Map<String, Object>>[];
  final _pageSwipes = <Map<String, Object>>[];
  final _preparations = <Map<String, Object>>[];
  final _layoutPhaseTimings = <Map<String, Object>>[];
  final _elapsed = Stopwatch();
  Map<String, Object>? _activeSwipe;
  bool _recording = false;
  int _completedRuns = 0;
  String _deviceModel = '';
  bool get isRecording => _recording;
  int get completedRuns => _completedRuns;
  int get pageChangeCount => _pageChanges.length;

  Future<int> loadCompletedRuns() async {
    final file = await _reportFile();
    if (!await file.exists()) return _completedRuns = 0;
    var count = 0;
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        final value = jsonDecode(line);
        if (value is Map && value['benchmark'] == 'quran_horizontal_page_turn') count++;
      } on FormatException { /* Ignore a trailing partial record. */ }
    }
    return _completedRuns = count;
  }

  Future<void> start({required String deviceModel}) async {
    if (_recording || _completedRuns >= maximumRuns) return;
    _frames.clear();
    _pageChanges.clear();
    _pageSwipes.clear();
    _preparations.clear();
    _layoutPhaseTimings.clear();
    _activeSwipe = null;
    _deviceModel = deviceModel.trim();
    _recording = true;
    _elapsed..reset()..start();
    WidgetsBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_recording) _frames.addAll(timings);
  }

  void recordPageChange(int page) {
    if (_recording) _pageChanges.add({'page': page, 'elapsed_ms': _elapsed.elapsedMicroseconds / 1000});
  }

  void recordSwipeStart({required double pagePosition}) {
    if (!_recording) return;
    if (_activeSwipe != null) {
      recordSwipeEnd(
        pagePosition: _activeSwipe!['last_drag_page'] as double,
        interrupted: true,
      );
    }
    final nowMs = _elapsed.elapsedMicroseconds / 1000;
    final swipe = <String, Object>{
      'start_page_position': pagePosition,
      'last_drag_page': pagePosition,
      'max_drag_distance_pages': 0.0,
      'start_elapsed_ms': nowMs,
    };
    _pageSwipes.add(swipe);
    _activeSwipe = swipe;
  }

  void recordSwipeUpdate({required double pagePosition}) {
    final swipe = _activeSwipe;
    if (!_recording || swipe == null) return;
    final start = swipe['start_page_position'] as double;
    final distance = (pagePosition - start).abs();
    swipe['last_drag_page'] = pagePosition;
    if (distance > (swipe['max_drag_distance_pages'] as double)) {
      swipe['max_drag_distance_pages'] = distance;
    }
  }

  void recordSwipeEnd({
    required double pagePosition,
    bool interrupted = false,
  }) {
    final swipe = _activeSwipe;
    if (!_recording || swipe == null) return;
    final endMs = _elapsed.elapsedMicroseconds / 1000;
    final startMs = swipe['start_elapsed_ms'] as double;
    final startPage = swipe['start_page_position'] as double;
    swipe
      ..['end_page_position'] = pagePosition
      ..['settled_page_index'] = pagePosition.round()
      ..['page_changed'] = pagePosition.round() != startPage.round()
      ..['end_elapsed_ms'] = endMs
      ..['duration_ms'] = endMs - startMs
      ..['interrupted'] = interrupted;
    _activeSwipe = null;
  }

  void recordPreparation({required int page, required int databaseUs, required int layoutUs, required int totalUs}) {
    if (_recording) {
      _preparations.add({
        'page': page,
        'database_ms': databaseUs / 1000,
        'layout_ms': layoutUs / 1000,
        'total_ms': totalUs / 1000,
        'elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      });
    }
  }

  void recordLayoutPhase({
    required int page,
    required String source,
    required String phase,
    required int durationUs,
    String? outcome,
  }) {
    if (!_recording || _layoutPhaseTimings.length >= 6000) return;
    final event = <String, Object>{
      'page': page,
      'source': source,
      'phase': phase,
      'duration_ms': durationUs / 1000,
      'elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
    };
    if (outcome != null) event['outcome'] = outcome;
    _layoutPhaseTimings.add(event);
  }

  Future<bool> stopAndSave() async {
    if (!_recording || _pageChanges.length < requiredPageChanges) return false;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    _elapsed.stop();
    _recording = false;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final build = _frames.map((f) => f.buildDuration.inMicroseconds).toList();
    final raster = _frames.map((f) => f.rasterDuration.inMicroseconds).toList();
    final total = _frames.map((f) => f.totalSpan.inMicroseconds).toList();
    final report = <String, Object?>{
      'schema_version': 1,
      'benchmark': 'quran_horizontal_page_turn',
      'run_number': _completedRuns + 1,
      'run_id': DateTime.now().toUtc().toIso8601String(),
      'build_mode': 'profile',
      'commit': const String.fromEnvironment('OBSERVANT_QURAN_BENCHMARK_GIT_SHA', defaultValue: 'not-supplied'),
      'device': {
        'model_user_entered': _deviceModel,
        'platform': Platform.operatingSystem,
        'os_runtime': Platform.operatingSystemVersion,
        'dart_runtime': Platform.version,
        'physical_width_px': view.physicalSize.width.round(),
        'physical_height_px': view.physicalSize.height.round(),
        'device_pixel_ratio': view.devicePixelRatio,
        'refresh_rate_hz': view.display.refreshRate,
      },
      'methodology': {
        'required_page_changes': requiredPageChanges,
        'frame_timing_source': 'WidgetsBinding.addTimingsCallback / FrameTiming',
        'page_preparation_source': 'QuranDbService.getAyahsByPage + QuranLayoutService.getPageCanvasItems',
        'layout_phase_source': 'QuranLayoutService local file, JSON validation, page lookup, remote fetch, and local cache write timings',
        'interaction': 'Manual turns on the production MushafPageScreen.',
        'frame_budget_60hz_ms': 16.67,
        'frame_budget_120hz_ms': 8.33,
      },
      'elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      'page_change_count': _pageChanges.length,
      'page_swipe_count': _pageSwipes.length,
      'page_swipes_that_changed_page': _pageSwipes.where((swipe) => swipe['page_changed'] == true).length,
      'page_swipes_without_page_change': _pageSwipes.where((swipe) => swipe['page_changed'] == false).length,
      'frame_count': _frames.length,
      'frame_build_ms': _summarize(build),
      'frame_raster_ms': _summarize(raster),
      'frame_total_span_ms': _summarize(total),
      'frames_over_16_67ms': total.where((v) => v > 16670).length,
      'frames_over_8_33ms': total.where((v) => v > 8330).length,
      'page_changes': _pageChanges,
      'page_swipes': _pageSwipes,
      'page_preparations': _preparations,
      'layout_phase_timings': _layoutPhaseTimings,
    };
    final file = await _reportFile();
    await file.writeAsString(jsonEncode(report) + '\n', mode: FileMode.append, flush: true);
    _completedRuns++;
    return true;
  }

  Map<String, Object?> _summarize(List<int> values) {
    if (values.isEmpty) return {'count': 0};
    values.sort();
    double p(double fraction) => values[((values.length - 1) * fraction).round()] / 1000;
    return {
      'count': values.length,
      'min': values.first / 1000,
      'p50': p(0.50),
      'p95': p(0.95),
      'p99': p(0.99),
      'max': values.last / 1000,
      'over_16_67ms': values.where((v) => v > 16670).length,
      'over_8_33ms': values.where((v) => v > 8330).length,
    };
  }

  Future<File> _reportFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(path.join(dir.path, 'quran_horizontal_baseline.jsonl'));
  }

  Future<void> shareReport() async {
    final file = await _reportFile();
    if (await file.exists()) {
      await Share.shareXFiles([XFile(file.path)], text: 'Quran horizontal page-turn baseline (JSONL).');
    }
  }
}

class QuranHorizontalBenchmarkOverlay extends StatefulWidget {
  const QuranHorizontalBenchmarkOverlay({super.key});
  @override
  State<QuranHorizontalBenchmarkOverlay> createState() => _QuranHorizontalBenchmarkOverlayState();
}

class _QuranHorizontalBenchmarkOverlayState extends State<QuranHorizontalBenchmarkOverlay> {
  final benchmark = QuranHorizontalBenchmark.instance;
  final model = TextEditingController();
  Timer? refresh;
  bool expanded = false;
  bool loading = true;
  String? message;

  @override
  void initState() {
    super.initState();
    if (benchmark.isRecording) {
      refresh = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (mounted) setState(() {});
      });
    }
    benchmark.loadCompletedRuns().then((_) {
      if (mounted) setState(() => loading = false);
    });
  }

  @override
  void dispose() {
    refresh?.cancel();
    model.dispose();
    super.dispose();
  }

  Future<void> start() async {
    if (model.text.trim().isEmpty) {
      setState(() => message = 'أدخل طراز الهاتف أولاً.');
      return;
    }
    await benchmark.start(deviceModel: model.text);
    if (!mounted) return;
    // The setup sheet closes immediately so it cannot block real page swipes.
    Navigator.of(context).pop();
  }

  Future<void> stop() async {
    final saved = await benchmark.stopAndSave();
    if (!mounted) return;
    if (!saved) {
      setState(() => message = 'يلزم 12 انتقال صفحة على الأقل؛ أكمل التقليب ثم أوقف التسجيل.');
      return;
    }
    refresh?.cancel();
    setState(() => message = 'حُفظ التشغيل ' + benchmark.completedRuns.toString() + ' من 3.');
  }

  @override
  Widget build(BuildContext context) {
    final recording = benchmark.isRecording;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Center(
          child: Material(
            elevation: 8,
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Icon(Icons.speed, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('قياس أداء المصحف الأفقي', style: TextStyle(fontWeight: FontWeight.w700))),
                      IconButton(
                        tooltip: 'إغلاق',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ]),
                    Text('التشغيلات المحفوظة: ' + benchmark.completedRuns.toString() + '/3', textDirection: TextDirection.rtl),
                    TextField(
                      controller: model,
                      enabled: !recording,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'طراز الهاتف (مثال: RMX3231)', isDense: true, border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 8),
                    const Text('ابدأ القياس، ثم نفّذ 6 تقليبات للأمام و6 للخلف. ستُغلق هذه اللوحة تلقائياً حتى لا تعيق تقليب الصفحات.', textDirection: TextDirection.rtl),
                    if (recording)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('انتقالات الصفحات: ' + benchmark.pageChangeCount.toString() + '/12', textDirection: TextDirection.rtl),
                      ),
                    if (message != null) Text(message!, textDirection: TextDirection.rtl),
                    if (!recording && !loading && benchmark.completedRuns < 3)
                      FilledButton.icon(onPressed: start, icon: const Icon(Icons.play_arrow), label: Text('بدء التشغيل ' + (benchmark.completedRuns + 1).toString() + ' من 3')),
                    if (recording)
                      FilledButton.icon(onPressed: stop, icon: const Icon(Icons.stop), label: const Text('إيقاف وحفظ التشغيل')),
                    if (benchmark.completedRuns > 0)
                      OutlinedButton.icon(onPressed: benchmark.shareReport, icon: const Icon(Icons.share), label: const Text('مشاركة ملف JSONL')),
                    if (benchmark.completedRuns > 0 && benchmark.completedRuns < 3 && !recording)
                      const Text('أغلق التطبيق تماماً وافتحه قبل التشغيل التالي. لا تمسح بيانات التطبيق.', textDirection: TextDirection.rtl, style: TextStyle(fontSize: 11)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
