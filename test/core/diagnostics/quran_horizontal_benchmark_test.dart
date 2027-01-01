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

  test('records overlapping reads across different pages', () async {
    await benchmark.start(deviceModel: 'test-device');
    final first = benchmark.beginLocalFileRead(
      page: 10, source: 'foreground', requestId: 'request-10',
      fileName: 'page_010.json',
    )!;
    final second = benchmark.beginLocalFileRead(
      page: 11, source: 'prefetch', requestId: 'request-11',
      fileName: 'page_011.json',
    )!;

    expect(benchmark.debugLocalFileReads.first['overlapping_pages'], [11]);
    expect(benchmark.debugLocalFileReads.last['overlapping_pages'], [10]);

    benchmark.finishLocalFileRead(
      readId: second, outcome: 'success', fileSizeBytes: 120, bytesRead: 120,
    );
    benchmark.finishLocalFileRead(
      readId: first, outcome: 'success', fileSizeBytes: 100, bytesRead: 100,
    );
    expect(benchmark.debugLocalFileReads, hasLength(2));
    expect(benchmark.debugLocalFileReads.first['total_duration_ms'], isA<double>());
  });

  test('records shared page request wait and its owner correlation', () async {
    await benchmark.start(deviceModel: 'test-device');
    benchmark.recordSharedLayoutRequestWait(
      page: 52, source: 'foreground', ownerSource: 'prefetch',
      ownerRequestId: 'layout-request-7', waiterRequestId: 'layout-waiter-8', durationUs: 51000,
      startElapsedUs: 1000, outcome: 'prefetch_satisfied_foreground',
    );

    final wait = benchmark.debugSharedLayoutWaits.single;
    expect(wait['page'], 52);
    expect(wait['owner_source'], 'prefetch');
    expect(wait['owner_request_id'], 'layout-request-7');
    expect(wait['waiter_request_id'], 'layout-waiter-8');
    expect(wait['wait_duration_ms'], 51.0);
    expect(wait['outcome'], 'prefetch_satisfied_foreground');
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
