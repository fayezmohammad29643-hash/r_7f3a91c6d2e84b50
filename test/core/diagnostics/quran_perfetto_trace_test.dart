import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/diagnostics/quran_perfetto_trace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(QuranPerfettoTrace.channelName);
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('emits paired async markers with stable names and cookies', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'beginAsyncSection') return {'supported': true, 'elapsed_realtime_ns': 1000000};
      if (call.method == 'endAsyncSection') return {'elapsed_realtime_ns': 2000000};
      return null;
    });
    final trace = QuranPerfettoTrace.forTesting(channel);
    final span = await trace.beginAsyncSpan(name: 'quran.file.open', page: 53, requestId: 'layout-request-8');
    expect(span, isNotNull);
    expect(span!.name, contains('p=53'));
    expect(span.name, contains('r=layout-request-8'));
    expect(await trace.endAsyncSpan(span), 2000000);
    expect(calls.map((call) => call.method), ['beginAsyncSection', 'endAsyncSection']);
    expect(calls[0].arguments['cookie'], calls[1].arguments['cookie']);
    expect(calls[0].arguments['name'], calls[1].arguments['name']);
  });

  test('returns null when native async tracing is unsupported', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => {'supported': false});
    final trace = QuranPerfettoTrace.forTesting(channel);
    expect(await trace.beginAsyncSpan(name: 'quran.file.open', page: 1), isNull);
    expect(trace.methodErrors, 0);
  });

  test('contains platform-channel errors', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'trace_unavailable');
    });
    final trace = QuranPerfettoTrace.forTesting(channel);
    expect(await trace.readDeviceMetadata(), isNull);
    expect(trace.methodErrors, 1);
  });
}
