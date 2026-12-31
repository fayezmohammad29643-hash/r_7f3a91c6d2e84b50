import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/diagnostics/quran_horizontal_benchmark.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final benchmark = QuranHorizontalBenchmark.instance;

  tearDown(() {
    benchmark.stopWithoutSavingForTest();
  });

  test('correlates nested layout phases with their parent operation', () async {
    await benchmark.start(deviceModel: 'test-device');

    await benchmark.traceOperation(
      name: 'visible_page_prepare',
      page: 3,
      source: 'foreground',
      action: () async {
        final startUs = benchmark.elapsedMicroseconds;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        benchmark.recordLayoutPhase(
          page: 3,
          source: 'foreground',
          phase: 'sqlite_page_read',
          durationUs: 2000,
          startElapsedUs: startUs,
          measurement: 'async_wall_wait',
          outcome: 'success',
        );
      },
    );

    final events = benchmark.debugTraceEvents;
    final start = events.firstWhere((event) =>
        event['type'] == 'operation_start' &&
        event['name'] == 'visible_page_prepare');
    final span = events.firstWhere((event) =>
        event['type'] == 'span' && event['name'] == 'sqlite_page_read');
    final end = events.firstWhere((event) =>
        event['type'] == 'operation_end' &&
        event['name'] == 'visible_page_prepare');

    expect(span['operation_id'], start['id']);
    expect(span['measurement'], 'async_wall_wait');
    expect(span['start_elapsed_ms'], isA<double>());
    expect(end['id'], start['id']);
    expect(end['duration_ms'], greaterThanOrEqualTo(0));
    expect(end['outcome'], 'success');
  });

  test('records failed operation outcome and error type', () async {
    await benchmark.start(deviceModel: 'test-device');

    await expectLater(
      benchmark.traceOperation<void>(
        name: 'failing_layout_phase',
        action: () async => throw const FormatException('bad layout'),
      ),
      throwsA(isA<FormatException>()),
    );

    final end = benchmark.debugTraceEvents.lastWhere((event) =>
        event['type'] == 'operation_end' &&
        event['name'] == 'failing_layout_phase');
    expect(end['outcome'], 'error');
    expect(end['error_type'], 'FormatException');
  });
}
