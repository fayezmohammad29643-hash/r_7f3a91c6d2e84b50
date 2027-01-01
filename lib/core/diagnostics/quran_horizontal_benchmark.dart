import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming;
import 'package:flutter/material.dart';
import 'quran_perfetto_trace.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const bool quranHorizontalBenchmarkEnabled = bool.fromEnvironment('OBSERVANT_ENABLE_QURAN_HORIZONTAL_BENCHMARK');

class QuranHorizontalBenchmark {
  QuranHorizontalBenchmark._();
  static final instance = QuranHorizontalBenchmark._();
  static const requiredPageChanges = 12;
  static const maximumRuns = 3;
  static const schemaVersion = 3;
  final _frames = <FrameTiming>[];
  final _pageChanges = <Map<String, Object>>[];
  final _pageSwipes = <Map<String, Object>>[];
  final _preparations = <Map<String, Object>>[];
  final _layoutPhaseTimings = <Map<String, Object>>[];
  final _traceEvents = <Map<String, Object?>>[];
  final _frameSamples = <Map<String, Object?>>[];
  final _renderMetrics = <int, Map<String, Object?>>{};
  final _localFileReads = <Map<String, Object?>>[];
  final _sharedLayoutWaits = <Map<String, Object?>>[];
  final _perfettoTraceMarkers = <Map<String, Object?>>[];
  final _perfettoInstantEvents = <Map<String, Object?>>[];
  final _perfettoClockSyncSamples = <Map<String, Object?>>[];
  Map<String, Object?>? _perfettoDeviceMetadata;
  int _pageChangeSequence = 0;
  int _swipeSequence = 0;
  final Map<String, Map<String, Object?>> _activeLocalFileReads = {};
  int _maxConcurrentLocalFileReads = 0;
  static final Object _traceZoneKey = Object();
  int _traceSequence = 0;
  int _frameSequence = 0;
  int? _visiblePage;
  final _elapsed = Stopwatch();
  Map<String, Object>? _activeSwipe;
  bool _recording = false;
  int _completedRuns = 0;
  String _deviceModel = '';
  bool get isRecording => _recording;
  int get elapsedMicroseconds => _elapsed.elapsedMicroseconds;
  @visibleForTesting
  List<Map<String, Object?>> get debugTraceEvents =>
      List<Map<String, Object?>>.unmodifiable(_traceEvents);
  @visibleForTesting
  List<Map<String, Object?>> get debugLocalFileReads =>
      List<Map<String, Object?>>.unmodifiable(_localFileReads);
  @visibleForTesting
  List<Map<String, Object?>> get debugSharedLayoutWaits =>
      List<Map<String, Object?>>.unmodifiable(_sharedLayoutWaits);
  @visibleForTesting
  List<Map<String, Object?>> get debugPerfettoTraceMarkers => List<Map<String, Object?>>.unmodifiable(_perfettoTraceMarkers);

  @visibleForTesting
  void stopWithoutSavingForTest() {
    if (!_recording) return;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    _elapsed.stop();
    _recording = false;
  }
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
        if (value is Map &&
            value['benchmark'] == 'quran_horizontal_page_turn' &&
            value['schema_version'] == schemaVersion) {
          count++;
        }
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
    _traceEvents.clear();
    _frameSamples.clear();
    _renderMetrics.clear();
    _localFileReads.clear();
    _sharedLayoutWaits.clear();
    _perfettoTraceMarkers.clear();
    _perfettoInstantEvents.clear();
    _perfettoClockSyncSamples.clear();
    _perfettoDeviceMetadata = null;
    _pageChangeSequence = 0;
    _swipeSequence = 0;
    _activeLocalFileReads.clear();
    _maxConcurrentLocalFileReads = 0;
    _traceSequence = 0;
    _frameSequence = 0;
    _visiblePage = null;
    _activeSwipe = null;
    _deviceModel = deviceModel.trim();
    _recording = true;
    _elapsed..reset()..start();
    await _capturePerfettoClockSync('start');
    WidgetsBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_recording) return;
    _frames.addAll(timings);
    final callbackElapsedMs = _elapsed.elapsedMicroseconds / 1000;
    for (var batchIndex = 0; batchIndex < timings.length; batchIndex++) {
      final timing = timings[batchIndex];
      _frameSamples.add({
        'frame_index': ++_frameSequence,
        if (_visiblePage != null) 'visible_page': _visiblePage,
        'page_change_sequence': _pageChangeSequence,
        if (_activeSwipe != null) 'active_swipe_id': _activeSwipe!['swipe_id'],
        'timing_callback_batch_size': timings.length,
        'timing_callback_batch_index': batchIndex,
        'callback_elapsed_ms': callbackElapsedMs,
        'vsync_overhead_ms': timing.vsyncOverhead.inMicroseconds / 1000,
        'build_ms': timing.buildDuration.inMicroseconds / 1000,
        'raster_ms': timing.rasterDuration.inMicroseconds / 1000,
        'total_span_ms': timing.totalSpan.inMicroseconds / 1000,
        'build_over_16_67ms': timing.buildDuration.inMicroseconds > 16670,
        'raster_over_16_67ms': timing.rasterDuration.inMicroseconds > 16670,
        'over_16_67ms': timing.totalSpan.inMicroseconds > 16670,
        'build_over_8_33ms': timing.buildDuration.inMicroseconds > 8330,
        'raster_over_8_33ms': timing.rasterDuration.inMicroseconds > 8330,
        'over_8_33ms': timing.totalSpan.inMicroseconds > 8330,
        'engine_timestamps_us': {
          'vsync_start': timing.timestampInMicroseconds(FramePhase.vsyncStart),
          'build_start': timing.timestampInMicroseconds(FramePhase.buildStart),
          'build_finish': timing.timestampInMicroseconds(FramePhase.buildFinish),
          'raster_start': timing.timestampInMicroseconds(FramePhase.rasterStart),
          'raster_finish': timing.timestampInMicroseconds(FramePhase.rasterFinish),
        },
      });
    }
  }

  /// Nested operations retain correlation through async gaps via Dart zones.
  Future<T> traceOperation<T>({
    required String name,
    required Future<T> Function() action,
    int? page,
    String? source,
    Map<String, Object?> details = const {},
  }) async {
    if (!_recording) return action();
    final id = 'op-${++_traceSequence}';
    final parentId = Zone.current[_traceZoneKey] as String?;
    final startUs = _elapsed.elapsedMicroseconds;
    if (_traceEvents.length < 20000) {
      _traceEvents.add({
        'type': 'operation_start',
        'id': id,
        if (parentId != null) 'parent_id': parentId,
        'name': name,
        if (page != null) 'page': page,
        if (source != null) 'source': source,
        'elapsed_ms': startUs / 1000,
        if (details.isNotEmpty) 'details': details,
      });
    }
    return runZoned(() async {
      var outcome = 'success';
      String? errorType;
      try {
        return await action();
      } catch (error) {
        outcome = 'error';
        errorType = error.runtimeType.toString();
        rethrow;
      } finally {
        final endUs = _elapsed.elapsedMicroseconds;
        if (_traceEvents.length < 20000) {
          _traceEvents.add({
            'type': 'operation_end',
            'id': id,
            if (parentId != null) 'parent_id': parentId,
            'name': name,
            if (page != null) 'page': page,
            if (source != null) 'source': source,
            'start_elapsed_ms': startUs / 1000,
            'end_elapsed_ms': endUs / 1000,
            'duration_ms': (endUs - startUs) / 1000,
            'outcome': outcome,
            if (errorType != null) 'error_type': errorType,
          });
        }
      }
    }, zoneValues: {_traceZoneKey: id});
  }

  void recordTraceSpan({
    required String name,
    required int durationUs,
    int? page,
    String? source,
    int? startElapsedUs,
    String? measurement,
    String? outcome,
    Map<String, Object?> details = const {},
  }) {
    if (!_recording || _traceEvents.length >= 20000) return;
    final operationId = Zone.current[_traceZoneKey] as String?;
    _traceEvents.add({
      'type': 'span',
      'id': 'span-${++_traceSequence}',
      if (operationId != null) 'operation_id': operationId,
      'name': name,
      if (page != null) 'page': page,
      if (source != null) 'source': source,
      'elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      if (startElapsedUs != null) 'start_elapsed_ms': startElapsedUs / 1000,
      'duration_ms': durationUs / 1000,
      if (measurement != null) 'measurement': measurement,
      if (outcome != null) 'outcome': outcome,
      if (details.isNotEmpty) 'details': details,
    });
  }

  /// Starts one physical local-file read. Overlap is tracked across pages.
  String? beginLocalFileRead({
    required int page,
    required String source,
    required String requestId,
    required String fileName,
  }) {
    if (!_recording) return null;
    final id = 'file-read-${++_traceSequence}';
    final startUs = _elapsed.elapsedMicroseconds;
    final overlappingIds = _activeLocalFileReads.keys.toList(growable: false);
    final overlappingPages = _activeLocalFileReads.values
        .map((read) => read['page'] as int).toSet().toList()..sort();
    final record = <String, Object?>{
      'read_id': id, 'request_id': requestId, 'page': page,
      'source': source, 'file_name': fileName,
      'start_elapsed_ms': startUs / 1000,
      'overlapping_read_ids': <String>[...overlappingIds],
      'overlapping_pages': <int>[...overlappingPages],
      'phases': <String, Object?>{},
    };
    _localFileReads.add(record);
    _activeLocalFileReads[id] = record;
    for (final active in _activeLocalFileReads.values) {
      if (identical(active, record)) continue;
      final ids = active['overlapping_read_ids'] as List<String>;
      if (!ids.contains(id)) ids.add(id);
      final pages = active['overlapping_pages'] as List<int>;
      if (!pages.contains(page)) { pages.add(page); pages.sort(); }
    }
    if (_activeLocalFileReads.length > _maxConcurrentLocalFileReads) {
      _maxConcurrentLocalFileReads = _activeLocalFileReads.length;
    }
    record['active_reads_at_start'] = _activeLocalFileReads.length;
    record['max_concurrent_reads_so_far'] = _maxConcurrentLocalFileReads;
    return id;
  }

  void markLocalFileReadStarted(String? readId) {
    if (!_recording || readId == null) return;
    final record = _localFileReads.firstWhere((entry) => entry['read_id'] == readId, orElse: () => <String, Object?>{});
    if (record.isNotEmpty) record['io_start_elapsed_ms'] = _elapsed.elapsedMicroseconds / 1000;
  }

  Future<QuranPerfettoSpan?> beginPerfettoSpan({required String name, int? page, String? source, String? requestId, Map<String, Object?> details = const {}}) async {
    if (!_recording || !QuranPerfettoTrace.instance.isEnabled) return null;
    final beginCallStartUs = _elapsed.elapsedMicroseconds;
    final span = await QuranPerfettoTrace.instance.beginAsyncSpan(name: name, page: page, requestId: requestId);
    final beginCallOverheadMs = (_elapsed.elapsedMicroseconds - beginCallStartUs) / 1000;
    if (span == null) return null;
    _perfettoTraceMarkers.add({'name': span.name, 'cookie': span.cookie,
      if (page != null) 'page': page, if (source != null) 'source': source,
      if (requestId != null) 'request_id': requestId,
      'start_elapsed_realtime_ns': span.startElapsedRealtimeNs,
      'start_dart_elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      'begin_channel_overhead_ms': beginCallOverheadMs,
      if (details.isNotEmpty) 'details': details, 'status': 'open'});
    return span;
  }

  Future<void> endPerfettoSpan(QuranPerfettoSpan? span) async {
    if (span == null) return;
    final endCallStartUs = _elapsed.elapsedMicroseconds;
    final endNs = await QuranPerfettoTrace.instance.endAsyncSpan(span);
    final endCallOverheadMs = (_elapsed.elapsedMicroseconds - endCallStartUs) / 1000;
    final record = _perfettoTraceMarkers.firstWhere((entry) => entry['cookie'] == span.cookie, orElse: () => <String, Object?>{});
    if (record.isEmpty) return;
    record['end_dart_elapsed_ms'] = _elapsed.elapsedMicroseconds / 1000;
    record['end_channel_overhead_ms'] = endCallOverheadMs;
    if (endNs != null) {
      record['end_elapsed_realtime_ns'] = endNs;
      record['native_duration_ms'] = (endNs - span.startElapsedRealtimeNs) / 1000000;
      record['status'] = 'complete';
    } else { record['status'] = 'end_marker_unavailable'; }
  }

  Future<void> recordPerfettoInstant({required String name, int? page, Map<String, Object?> details = const {}}) async {
    if (!_recording || !QuranPerfettoTrace.instance.isEnabled) return;
    final timestamp = await QuranPerfettoTrace.instance.instant('quran.$name${page == null ? '' : ' page=$page'}');
    _perfettoInstantEvents.add({'name': name, if (page != null) 'page': page,
      'dart_elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      if (timestamp != null) 'android_elapsed_realtime_ns': timestamp,
      if (details.isNotEmpty) 'details': details,
      'status': timestamp == null ? 'unavailable' : 'recorded'});
  }

  Future<void> _capturePerfettoClockSync(String label) async {
    if (!QuranPerfettoTrace.instance.isEnabled) return;
    final beforeUs = _elapsed.elapsedMicroseconds;
    final metadata = await QuranPerfettoTrace.instance.readDeviceMetadata();
    final afterUs = _elapsed.elapsedMicroseconds;
    if (metadata == null) return;
    final nativeNs = metadata['elapsed_realtime_ns'];
    if (nativeNs is! num) return;
    _perfettoDeviceMetadata = Map<String, Object?>.from(metadata)..remove('elapsed_realtime_ns');
    final midpointUs = (beforeUs + afterUs) / 2;
    _perfettoClockSyncSamples.add({'label': label, 'dart_elapsed_midpoint_us': midpointUs.round(),
      'android_elapsed_realtime_ns': nativeNs.toInt(), 'device_state': _perfettoDeviceMetadata,
      'dart_call_round_trip_us': afterUs - beforeUs,
      'android_minus_dart_offset_ns': nativeNs.toInt() - (midpointUs * 1000).round(),
      'uncertainty_ns': ((afterUs - beforeUs) * 500).round(), 'clock_source': 'BOOTTIME'});
  }

  void recordLocalFileReadPhase({
    required String readId, required String phase, required int durationUs,
    required int startElapsedUs, required String outcome,
    Map<String, Object?> details = const {},
  }) {
    if (!_recording) return;
    final record = _localFileReads.firstWhere(
      (entry) => entry['read_id'] == readId, orElse: () => <String, Object?>{},
    );
    if (record.isEmpty) return;
    (record['phases'] as Map<String, Object?>)[phase] = <String, Object?>{
      'duration_ms': durationUs / 1000,
      'start_elapsed_ms': startElapsedUs / 1000,
      'outcome': outcome,
      if (details.isNotEmpty) 'details': details,
    };
    recordTraceSpan(
      name: 'local_file_$phase', page: record['page'] as int?,
      source: record['source'] as String?, durationUs: durationUs,
      startElapsedUs: startElapsedUs,
      measurement: 'async_or_sync_stage_elapsed', outcome: outcome,
      details: {'read_id': readId, 'request_id': record['request_id'], ...details},
    );
  }

  void finishLocalFileRead({
    required String readId, required String outcome,
    int? fileSizeBytes, int? bytesRead, int? decodedCharacters,
    String? errorType,
  }) {
    if (!_recording) return;
    final record = _localFileReads.firstWhere(
      (entry) => entry['read_id'] == readId, orElse: () => <String, Object?>{},
    );
    if (record.isEmpty) return;
    final endUs = _elapsed.elapsedMicroseconds;
    final startUs = (((record['io_start_elapsed_ms'] ?? record['start_elapsed_ms']) as num) * 1000).round();
    final rawTotalMs = (endUs - startUs) / 1000;
    final phaseMarkerOverheadMs = _perfettoTraceMarkers.where((marker) =>
      (marker['name'] as String).startsWith('quran.file.') &&
      marker['details'] is Map && (marker['details'] as Map)['read_id'] == readId
    ).fold<double>(0.0, (total, marker) => total +
      ((marker['begin_channel_overhead_ms'] as num?)?.toDouble() ?? 0.0) +
      ((marker['end_channel_overhead_ms'] as num?)?.toDouble() ?? 0.0));
    final adjustedTotalMs = rawTotalMs - phaseMarkerOverheadMs;
    record.addAll({'end_elapsed_ms': endUs / 1000, 'io_end_elapsed_ms': endUs / 1000,
      'raw_total_duration_ms': rawTotalMs,
      'perfetto_marker_overhead_ms': phaseMarkerOverheadMs,
      'total_duration_ms': adjustedTotalMs > 0 ? adjustedTotalMs : 0.0,
      'outcome': outcome,
      if (fileSizeBytes != null) 'file_size_bytes': fileSizeBytes,
      if (bytesRead != null) 'bytes_read': bytesRead,
      if (decodedCharacters != null) 'decoded_characters': decodedCharacters,
      if (errorType != null) 'error_type': errorType,
      'active_reads_at_end': _activeLocalFileReads.length,
    });
    _activeLocalFileReads.remove(readId);
    record['active_reads_after_end'] = _activeLocalFileReads.length;
  }

  void recordSharedLayoutRequestWait({
    required int page, required String source, required String ownerSource,
    required String? ownerRequestId, required String waiterRequestId, required int durationUs,
    required int startElapsedUs, required String outcome,
  }) {
    if (!_recording) return;
    final event = <String, Object?>{
      'page': page, 'request_source': source, 'owner_source': ownerSource,
      if (ownerRequestId != null) 'owner_request_id': ownerRequestId,
      'waiter_request_id': waiterRequestId,
      'wait_duration_ms': durationUs / 1000,
      'start_elapsed_ms': startElapsedUs / 1000,
      'end_elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      'outcome': outcome,
    };
    _sharedLayoutWaits.add(event);
    recordTraceSpan(
      name: 'shared_layout_request_wait', page: page, source: source,
      durationUs: durationUs, startElapsedUs: startElapsedUs,
      measurement: 'async_wait_for_shared_request', outcome: outcome,
      details: {'owner_source': ownerSource,
        if (ownerRequestId != null) 'owner_request_id': ownerRequestId,
        'waiter_request_id': waiterRequestId},
    );
  }
  void recordTextMeasurement({
    required int page,
    required bool cacheHit,
    required int durationUs,
    required int textLength,
    required bool isMarker,
  }) {
    if (!_recording) return;
    final metric = _renderMetrics.putIfAbsent(page, () => {
      'page': page,
      'text_measure_calls': 0,
      'text_measure_cache_hits': 0,
      'text_measure_cache_misses': 0,
      'text_painter_layout_count': 0,
      'text_painter_layout_ms': 0.0,
      'measured_text_characters': 0,
      'ayah_marker_measurements': 0,
      'word_measurements': 0,
    });
    metric['text_measure_calls'] = (metric['text_measure_calls'] as int) + 1;
    final hitKey = cacheHit ? 'text_measure_cache_hits' : 'text_measure_cache_misses';
    metric[hitKey] = (metric[hitKey] as int) + 1;
    metric['measured_text_characters'] = (metric['measured_text_characters'] as int) + textLength;
    final kindKey = isMarker ? 'ayah_marker_measurements' : 'word_measurements';
    metric[kindKey] = (metric[kindKey] as int) + 1;
    if (!cacheHit) {
      metric['text_painter_layout_count'] = (metric['text_painter_layout_count'] as int) + 1;
      metric['text_painter_layout_ms'] = (metric['text_painter_layout_ms'] as double) + durationUs / 1000;
    }
  }

  void recordPageChange(int page) {
    if (!_recording) return;
    _visiblePage = page;
    final sequence = ++_pageChangeSequence;
    _pageChanges.add({'page': page, 'sequence': sequence,
      'elapsed_ms': _elapsed.elapsedMicroseconds / 1000,
      'frame_index_at_callback': _frameSequence,
      if (_activeSwipe != null) 'swipe_id': _activeSwipe!['swipe_id'] as String});
    unawaited(recordPerfettoInstant(name: 'page_change', page: page, details: {'sequence': sequence}));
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
      'swipe_id': 'swipe-${++_swipeSequence}',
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
      ..['interrupted'] = interrupted
      ..['page_change_sequence_end'] = _pageChangeSequence;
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
    int? startElapsedUs,
    String measurement = 'wall_or_sync_elapsed',
    String? outcome,
    Map<String, Object?> details = const {},
  }) {
    if (!_recording || _layoutPhaseTimings.length >= 6000) return;
    final endUs = _elapsed.elapsedMicroseconds;
    final operationId = Zone.current[_traceZoneKey] as String?;
    final event = <String, Object>{
      'page': page,
      'source': source,
      'phase': phase,
      'duration_ms': durationUs / 1000,
      'elapsed_ms': endUs / 1000,
      if (startElapsedUs != null) 'start_elapsed_ms': startElapsedUs / 1000,
      'measurement': measurement,
      if (operationId != null) 'operation_id': operationId,
    };
    if (outcome != null) event['outcome'] = outcome;
    if (details.isNotEmpty) event['details'] = details;
    _layoutPhaseTimings.add(event);
    recordTraceSpan(
      name: phase,
      page: page,
      source: source,
      durationUs: durationUs,
      startElapsedUs: startElapsedUs,
      measurement: measurement,
      outcome: outcome,
      details: details,
    );
  }

  Future<bool> stopAndSave() async {
    if (!_recording || _pageChanges.length < requiredPageChanges) return false;
    await _capturePerfettoClockSync('end');
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    _elapsed.stop();
    _recording = false;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final build = _frames.map((f) => f.buildDuration.inMicroseconds).toList();
    final raster = _frames.map((f) => f.rasterDuration.inMicroseconds).toList();
    final total = _frames.map((f) => f.totalSpan.inMicroseconds).toList();
    final report = <String, Object?>{
      'schema_version': schemaVersion,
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
        'layout_phase_source': 'Nested phase spans with operation correlation.',
        'trace_semantics': 'Async durations are wall time (work plus waiting); synchronous durations are UI-isolate elapsed time, not pure CPU samples. Nested spans overlap and must not be summed as disjoint time.',
        'diagnostic_scope': 'SQLite open/query/row mapping, page preparation, manifest and page IO, JSON validation/materialization, ayah mapping, line/canvas construction, widget preparation, uniform per-device typography policy (without per-page token-width measurement), and per-frame engine timestamps.',
        'trace_event_limit_per_run': 20000,
        'frame_page_attribution': 'Visible-page snapshot at FrameTiming callback; batch size/index are included because a callback may deliver multiple completed frames.',
        'perfetto_marker_semantics': 'Native Android Trace async sections use BOOTTIME timestamps. Marker channel round-trips are outside each measured file-stage stopwatch.',
        'perfetto_clock_correlation': 'Use perfetto.clock_sync_samples to map Dart elapsed microseconds to Android BOOTTIME nanoseconds; uncertainty is half the channel round-trip.',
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
      'trace_events': _traceEvents,
      'frame_samples': _frameSamples,
      'render_metrics_by_page': _renderMetrics.values.toList(),
      'frame_metrics_by_page': _summarizeFramesByPage(),
      'perfetto': {'enabled_in_build': QuranPerfettoTrace.instance.isEnabled,
        'native_trace_supported': _perfettoDeviceMetadata?['trace_supported'] == true,
        'clock_source': 'BOOTTIME', 'device_metadata': _perfettoDeviceMetadata,
        'clock_sync_samples': _perfettoClockSyncSamples,
        'marker_count': _perfettoTraceMarkers.length,
        'instant_event_count': _perfettoInstantEvents.length,
        'method_channel_errors': QuranPerfettoTrace.instance.methodErrors},
      'perfetto_trace_markers': _perfettoTraceMarkers,
      'perfetto_instant_events': _perfettoInstantEvents,
      'local_file_reads': _localFileReads,
      'shared_layout_request_waits': _sharedLayoutWaits,
      'local_file_read_concurrency': {
        'max_concurrent_reads': _maxConcurrentLocalFileReads,
        'unfinished_reads_at_save': _activeLocalFileReads.length,
      },
    };
    final file = await _reportFile();
    await file.writeAsString(jsonEncode(report) + '\n', mode: FileMode.append, flush: true);
    _completedRuns++;
    return true;
  }

  List<Map<String, Object?>> _summarizeFramesByPage() {
    final byPage = <int, List<Map<String, Object?>>>{};
    for (final sample in _frameSamples) {
      final page = sample['visible_page'];
      if (page is int) byPage.putIfAbsent(page, () => []).add(sample);
    }
    final pages = byPage.keys.toList()..sort();
    return pages.map((page) {
      final samples = byPage[page]!;
      List<int> micros(String key) => samples.map((sample) => ((sample[key] as num) * 1000).round()).toList();
      final build = micros('build_ms'), raster = micros('raster_ms'), total = micros('total_span_ms');
      return <String, Object?>{'page': page, 'frame_count': samples.length,
        'build_ms': _summarize(build), 'raster_ms': _summarize(raster), 'total_span_ms': _summarize(total),
        'raster_over_16_67ms': raster.where((value) => value > 16670).length,
        'total_over_16_67ms': total.where((value) => value > 16670).length,
        'callback_batch_sizes': (samples.map((sample) => sample['timing_callback_batch_size'] as int).toSet().toList()..sort())};
    }).toList();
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
