import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/dev/codemirror6_lifecycle_diagnostics.dart';

void main() {
  group('CodeMirrorLifecycleDiagnostics', () {
    test('new WebView sessions invalidate messages from older sessions', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();

      final first = diagnostics.beginSession();
      final second = diagnostics.beginSession();

      expect(first, 1);
      expect(second, 2);
      expect(diagnostics.isCurrentSession(first), isFalse);
      expect(diagnostics.isCurrentSession(second), isTrue);
      expect(diagnostics.webViewRecreations, 1);

      diagnostics.dispose();

      expect(diagnostics.isCurrentSession(second), isFalse);
      expect(() => diagnostics.beginSession(), throwsStateError);
    });

    test('background and resume transitions are counted once per interval', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();

      diagnostics.recordBackgrounded();
      diagnostics.recordBackgrounded();
      expect(diagnostics.backgroundTransitions, 1);
      expect(diagnostics.isBackgrounded, isTrue);

      expect(diagnostics.recordResumed(), isTrue);
      expect(diagnostics.recordResumed(), isFalse);
      expect(diagnostics.resumeTransitions, 1);
      expect(diagnostics.isBackgrounded, isFalse);
    });

    test('viewport baseline is not counted as a resize', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();

      expect(diagnostics.recordViewport('360x800@2.0'), isFalse);
      expect(diagnostics.recordViewport('360x800@2.0'), isFalse);
      expect(diagnostics.recordViewport('800x360@2.0'), isTrue);
      expect(diagnostics.viewportChanges, 1);
    });

    test('heartbeat gaps track maximum delay and one stall per gap', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();
      final start = DateTime.utc(2026, 12, 20, 12);

      diagnostics.recordHeartbeat(start);
      diagnostics.recordHeartbeat(start.add(const Duration(seconds: 1)));

      expect(
        diagnostics.detectStall(
          start.add(const Duration(seconds: 5)),
          const Duration(seconds: 3),
        ),
        isTrue,
      );
      expect(
        diagnostics.detectStall(
          start.add(const Duration(seconds: 6)),
          const Duration(seconds: 3),
        ),
        isFalse,
      );
      expect(diagnostics.suspectedStalls, 1);

      diagnostics.recordHeartbeat(start.add(const Duration(seconds: 6)));
      expect(diagnostics.maximumHeartbeatGapMs, 5000);
      expect(
        diagnostics.detectStall(
          start.add(const Duration(seconds: 10)),
          const Duration(seconds: 3),
        ),
        isTrue,
      );
      expect(diagnostics.suspectedStalls, 2);
    });

    test('background timer gaps are not reported as UI stalls', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();
      final start = DateTime.utc(2026, 12, 20, 12);

      diagnostics.recordHeartbeat(start);
      diagnostics.recordBackgrounded();

      expect(
        diagnostics.detectStall(
          start.add(const Duration(minutes: 2)),
          const Duration(seconds: 3),
        ),
        isFalse,
      );

      diagnostics.recordResumed();
      expect(
        diagnostics.detectStall(
          start.add(const Duration(minutes: 2, seconds: 1)),
          const Duration(seconds: 3),
        ),
        isFalse,
      );
      diagnostics.recordHeartbeat(
        start.add(const Duration(minutes: 2, seconds: 1)),
      );
      expect(
        diagnostics.detectStall(
          start.add(const Duration(minutes: 2, seconds: 5)),
          const Duration(seconds: 3),
        ),
        isTrue,
      );
    });

    test('records discarded messages from retired sessions', () {
      final diagnostics = CodeMirrorLifecycleDiagnostics();

      diagnostics.recordStaleMessage();
      diagnostics.recordStaleMessage();

      expect(diagnostics.staleMessages, 2);
    });
  });
}
