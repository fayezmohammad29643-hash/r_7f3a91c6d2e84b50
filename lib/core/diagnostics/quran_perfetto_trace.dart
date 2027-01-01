import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const bool quranPerfettoTraceEnabled = bool.fromEnvironment('OBSERVANT_ENABLE_QURAN_PERFETTO');

@immutable
class QuranPerfettoSpan {
  const QuranPerfettoSpan({required this.cookie, required this.name, required this.startElapsedRealtimeNs});
  final int cookie;
  final String name;
  final int startElapsedRealtimeNs;
}

/// Emits Android Trace async slices only in the dedicated profile benchmark APK.
/// MethodChannel round-trips are kept outside the measured file-stage stopwatch.
class QuranPerfettoTrace {
  QuranPerfettoTrace._(this._channel, {required bool enabled}) : _enabled = enabled;
  static const channelName = 'observant/quran_perfetto';
  static final instance = QuranPerfettoTrace._(const MethodChannel(channelName),
      enabled: quranPerfettoTraceEnabled && Platform.isAndroid);

  @visibleForTesting
  QuranPerfettoTrace.forTesting(MethodChannel channel, {bool enabled = true})
      : _channel = channel, _enabled = enabled;

  final MethodChannel _channel;
  final bool _enabled;
  int _nextCookie = 0;
  int _methodErrors = 0;
  bool get isEnabled => _enabled;
  int get methodErrors => _methodErrors;

  Future<Map<String, Object?>?> readDeviceMetadata() async {
    if (!_enabled) return null;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('getTraceMetadata');
      return result == null ? null : Map<String, Object?>.from(result);
    } catch (_) {
      _methodErrors++;
      return null;
    }
  }

  Future<QuranPerfettoSpan?> beginAsyncSpan({required String name, int? page, String? requestId}) async {
    if (!_enabled) return null;
    final cookie = ++_nextCookie;
    final suffix = [if (page != null) 'p=$page', if (requestId != null && requestId.isNotEmpty) 'r=$requestId'].join(' ');
    final fullName = suffix.isEmpty ? name : '$name $suffix';
    final traceName = fullName.length <= 120 ? fullName : fullName.substring(0, 120);
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('beginAsyncSection', {'name': traceName, 'cookie': cookie});
      if (result?['supported'] != true) return null;
      final timestamp = result?['elapsed_realtime_ns'];
      if (timestamp is! num) return null;
      return QuranPerfettoSpan(cookie: cookie, name: traceName, startElapsedRealtimeNs: timestamp.toInt());
    } catch (_) {
      _methodErrors++;
      return null;
    }
  }

  Future<int?> endAsyncSpan(QuranPerfettoSpan? span) async {
    if (!_enabled || span == null) return null;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('endAsyncSection', {'name': span.name, 'cookie': span.cookie});
      final timestamp = result?['elapsed_realtime_ns'];
      return timestamp is num ? timestamp.toInt() : null;
    } catch (_) {
      _methodErrors++;
      return null;
    }
  }

  Future<int?> instant(String name) async {
    if (!_enabled) return null;
    final traceName = name.length <= 120 ? name : name.substring(0, 120);
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('instant', {'name': traceName});
      final timestamp = result?['elapsed_realtime_ns'];
      return timestamp is num ? timestamp.toInt() : null;
    } catch (_) {
      _methodErrors++;
      return null;
    }
  }
}
