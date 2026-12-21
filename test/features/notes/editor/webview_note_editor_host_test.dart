import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_webview_driver.dart';
import 'package:observant/features/notes/editor/host/note_editor_presentation.dart';
import 'package:observant/features/notes/editor/host/webview_note_editor_host.dart';

class _FakeWebViewDriver implements NoteEditorWebViewDriver {
  VoidCallback? _onPageStarted;
  void Function(int errorCode, String description)? _onMainFrameError;
  VoidCallback? _onRendererGone;
  ValueChanged<String>? _onMessage;

  final scripts = <String>[];
  Object? healthCheckResult = true;

  @override
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required VoidCallback onRendererGone,
    required ValueChanged<String> onMessage,
  }) async {
    _onPageStarted = onPageStarted;
    _onMainFrameError = onMainFrameError;
    _onRendererGone = onRendererGone;
    _onMessage = onMessage;
  }

  @override
  Future<void> loadEditorAsset() async {
    _onPageStarted?.call();
  }

  @override
  Future<void> runJavaScript(String source) async {
    scripts.add(source);
  }

  @override
  Future<Object?> runJavaScriptReturningResult(String source) async =>
      healthCheckResult;

  @override
  Future<void> dispose() async {}

  @override
  Widget buildSurface() => const SizedBox.shrink();

  void send(Map<String, Object?> message) {
    _onMessage?.call(
      jsonEncode({'protocolVersion': 1, 'editorId': null, ...message}),
    );
  }

  void failMainFrame() {
    _onMainFrameError?.call(-2, 'main frame load failed');
  }

  void terminateRenderer() => _onRendererGone?.call();

  Map<String, dynamic> get latestInitializePayload {
    final script = scripts.lastWhere(
      (value) => value.startsWith('window.ObservantCodeMirror.initialize('),
    );
    final match = RegExp(r'initialize\((.*)\);').firstMatch(script);
    if (match == null) throw StateError('initialize_payload_missing');
    return jsonDecode(match.group(1)!) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> initializeDocument() async {
    send({'type': 'ready'});
    await Future<void>.delayed(Duration.zero);
    final payload = latestInitializePayload;
    send({
      'type': 'initialized',
      'editorId': payload['editorId'],
      'sequence': payload['revision'],
    });
    await Future<void>.delayed(Duration.zero);
    return payload;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WebViewNoteEditorHost lifecycle', () {
    late List<_FakeWebViewDriver> drivers;
    late WebViewNoteEditorHost host;

    setUp(() {
      drivers = [];
      host = WebViewNoteEditorHost(
        driverFactory: ({required Key surfaceKey}) {
          final driver = _FakeWebViewDriver();
          drivers.add(driver);
          return driver;
        },
      );
    });

    tearDown(() async {
      await host.dispose();
    });

    test(
      'initialization is idempotent and commands require editorReady',
      () async {
        await host.initialize();
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'initial',
        );

        expect(drivers, hasLength(1));
        expect(host.isReady, isFalse);
        await expectLater(
          host.executeCommand(NoteEditorCommand.focus),
          throwsA(isA<StateError>()),
        );

        await drivers.single.initializeDocument();
        expect(host.isReady, isTrue);
        await host.executeCommand(NoteEditorCommand.focus);
        expect(
          drivers.single.scripts,
          contains('window.ObservantCodeMirror.focusEditor();'),
        );
      },
    );

    test(
      'opening a new document reuses the page but rotates the editor ID',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'first',
        );
        final firstPayload = await drivers.single.initializeDocument();

        await host.openDocument(
          documentId: 'note-2',
          sessionId: 'session-2',
          markdown: 'second',
        );
        final secondPayload = drivers.single.latestInitializePayload;

        expect(drivers, hasLength(1));
        expect(secondPayload['editorId'], isNot(firstPayload['editorId']));
        expect(secondPayload['document'], 'second');
        expect(host.isReady, isFalse);

        drivers.single.send({
          'type': 'initialized',
          'editorId': secondPayload['editorId'],
          'sequence': secondPayload['revision'],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
      },
    );

    test('ignores events from replaced documents and disposed hosts', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'first',
      );
      final firstPayload = await drivers.single.initializeDocument();

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      await host.openDocument(
        documentId: 'note-2',
        sessionId: 'session-2',
        markdown: 'second',
      );
      final secondPayload = drivers.single.latestInitializePayload;
      drivers.single.send({
        'type': 'initialized',
        'editorId': secondPayload['editorId'],
        'sequence': secondPayload['revision'],
      });
      await Future<void>.delayed(Duration.zero);

      drivers.single.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 5, 'insert': 'stale'},
        ],
      });
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        ),
        isEmpty,
      );

      await host.dispose();
      final eventCountAtDispose = events.length;
      drivers.single.send({
        'type': 'change',
        'editorId': secondPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'after dispose'},
        ],
      });
      expect(events, hasLength(eventCountAtDispose));
      await subscription.cancel();
    });

    test('recreates the WebView after main-frame failure and restores the accepted mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'before',
      );
      final firstPayload = await drivers.single.initializeDocument();

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      drivers.single.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'latest mirror'},
        ],
      });

      drivers.single.failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));
      expect(host.isReady, isFalse);
      expect(host.activeDocumentId, 'note-1');
      expect(
        events.map((event) => event.type),
        contains(NoteEditorHostEventType.recovering),
      );

      final recoveredPayload = await drivers[1].initializeDocument();
      expect(recoveredPayload['document'], 'latest mirror');
      expect(recoveredPayload['revision'], 1);
      expect(recoveredPayload['editorId'], isNot(firstPayload['editorId']));
      expect(host.isReady, isTrue);

      final eventCountAfterRecovery = events.length;
      drivers.first.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 2,
        'baseRevision': 1,
        'changes': [
          {'from': 0, 'to': 12, 'insert': 'stale callback'},
        ],
      });
      expect(events, hasLength(eventCountAfterRecovery));
      await subscription.cancel();
    });

    test(
      'recovers after the native Android renderer termination callback',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-renderer',
          sessionId: 'session-renderer',
          markdown: 'before renderer death',
        );
        final firstPayload = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': firstPayload['editorId'],
          'sequence': 1,
          'baseRevision': 0,
          'changes': [
            {
              'from': 0,
              'to': 'before renderer death'.length,
              'insert': 'latest accepted mirror',
            },
          ],
        });
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        drivers.single.terminateRenderer();
        await Future<void>.delayed(Duration.zero);

        expect(drivers, hasLength(2));
        expect(host.isReady, isFalse);
        expect(
          events.map((event) => event.errorCode),
          contains('webview_renderer_terminated'),
        );
        final recovered = await drivers[1].initializeDocument();
        expect(recovered['document'], 'latest accepted mirror');
        expect(recovered['revision'], 1);
        expect(recovered['editorId'], isNot(firstPayload['editorId']));
        expect(host.isReady, isTrue);

        final eventCountAfterRecovery = events.length;
        drivers.first.terminateRenderer();
        drivers.first.send({
          'type': 'change',
          'editorId': firstPayload['editorId'],
          'sequence': 2,
          'baseRevision': 1,
          'changes': [
            {'from': 0, 'to': 22, 'insert': 'stale renderer text'},
          ],
        });
        expect(drivers, hasLength(2));
        expect(events, hasLength(eventCountAfterRecovery));
        await subscription.cancel();
      },
    );

    test('rejects malformed or overlapping changes without mutating the recovery mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-security',
        sessionId: 'session-security',
        markdown: 'abcdef',
      );
      final payload = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.send({
        'type': 'change',
        'editorId': payload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 1, 'to': 4, 'insert': 'first'},
          {'from': 3, 'to': 5, 'insert': 'overlap'},
        ],
      });

      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        ),
        isEmpty,
      );

      drivers.single.failMainFrame();
      await Future<void>.delayed(Duration.zero);
      final recovered = await drivers[1].initializeDocument();
      expect(recovered['document'], 'abcdef');
      expect(recovered['revision'], 0);
      await subscription.cancel();
    });

    test('rejects out-of-range selection messages from the bridge', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-selection',
        sessionId: 'session-selection',
        markdown: 'short',
      );
      final payload = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.send({
        'type': 'selection',
        'editorId': payload['editorId'],
        'anchor': 999,
        'head': 0,
        'hasFocus': true,
      });

      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        isEmpty,
      );
      await subscription.cancel();
    });

    test(
      'updates presentation without replacing the active editor session',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-presentation',
          sessionId: 'session-presentation',
          markdown: '# Keep source and selection',
        );
        final initialized = await drivers.single.initializeDocument();

        expect(
          initialized['presentation'],
          NoteEditorPresentation.defaults.toJson(),
        );

        const darkArabic = NoteEditorPresentation(
          brightness: 'dark',
          languageTag: 'ar',
          fallbackDirection: 'rtl',
          fontSize: 24,
          lineHeight: 1.7,
          fontFamily: 'monospace',
          surface: '#101318',
          foreground: '#F4F6F8',
          muted: '#B9C1CC',
          accent: '#A8C7FA',
          border: '#424A55',
          selectionBackground: '#344B70',
          activeLineBackground: '#202832',
          gutterBackground: '#171D25',
          gutterForeground: '#A0AAB8',
          cursor: '#A8C7FA',
          viewportWidth: 360,
          viewportHeight: 280,
          devicePixelRatio: 2,
          safeAreaTop: 24,
          safeAreaBottom: 24,
          keyboardInsetBottom: 260,
          keyboardVisible: true,
        );

        await host.updatePresentation(darkArabic);

        expect(host.isReady, isTrue);
        expect(host.activeDocumentId, 'note-presentation');
        expect(host.activeSessionId, 'session-presentation');
        expect(drivers, hasLength(1));
        final script = drivers.single.scripts.last;
        expect(
          script,
          startsWith('window.ObservantCodeMirror?.setPresentation('),
        );
        final match = RegExp(r'setPresentation\((.*)\);').firstMatch(script);
        expect(match, isNotNull);
        expect(jsonDecode(match!.group(1)!)['languageTag'], 'ar');
        expect(jsonDecode(match.group(1)!)['keyboardVisible'], isTrue);
      },
    );

    test(
      'applies presentation changes after page-ready but before document-ready',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-presentation-race',
          sessionId: 'session-presentation-race',
          markdown: 'Race-safe presentation',
        );

        // ready creates the JavaScript API and starts initialize(), but the
        // editor has not sent initialized yet.
        drivers.single.send({'type': 'ready'});
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isFalse);
        final initializePayload = drivers.single.latestInitializePayload;

        const presentation = NoteEditorPresentation(
          brightness: 'dark',
          languageTag: 'ar',
          fallbackDirection: 'rtl',
          fontSize: 20,
          lineHeight: 1.65,
          fontFamily: 'monospace',
          surface: '#17191D',
          foreground: '#FFFFFF',
          muted: '#C4C7CF',
          accent: '#A8C7FA',
          border: '#50545C',
          selectionBackground: '#344B70',
          activeLineBackground: '#242831',
          gutterBackground: '#1C2027',
          gutterForeground: '#B9C1CC',
          cursor: '#A8C7FA',
          viewportWidth: 360,
          viewportHeight: 260,
          devicePixelRatio: 2,
          safeAreaTop: 24,
          safeAreaBottom: 24,
          keyboardInsetBottom: 280,
          keyboardVisible: true,
        );
        await host.updatePresentation(presentation);

        expect(host.isReady, isFalse);
        expect(
          drivers.single.scripts.last,
          startsWith('window.ObservantCodeMirror?.setPresentation('),
        );
        expect(
          initializePayload['presentation'],
          NoteEditorPresentation.defaults.toJson(),
        );

        drivers.single.send({
          'type': 'initialized',
          'editorId': initializePayload['editorId'],
          'sequence': initializePayload['revision'],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
        expect(drivers, hasLength(1));
      },
    );

    test('retires snapshot requests when the page is replaced', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'safe mirror',
      );
      await drivers.single.initializeDocument();

      final pendingSnapshot = host.requestSnapshot(
        timeout: const Duration(seconds: 2),
      );
      await Future<void>.delayed(Duration.zero);
      drivers.single.failMainFrame();

      await expectLater(pendingSnapshot, throwsA(isA<StateError>()));
    });

    test(
      'checks the live page on resume and rebuilds an unresponsive view',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'saved mirror',
        );
        await drivers.single.initializeDocument();
        drivers.single.healthCheckResult = false;

        await host.handleAppResume();

        expect(drivers, hasLength(2));
        expect(host.isReady, isFalse);
        final recoveredPayload = await drivers[1].initializeDocument();
        expect(recoveredPayload['document'], 'saved mirror');
        expect(host.isReady, isTrue);
      },
    );

    test(
      'close clears the document and dispose destroys the page EditorView',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'private document',
        );
        await drivers.single.initializeDocument();

        await host.closeDocument();
        expect(host.isReady, isFalse);
        expect(host.activeDocumentId, isNull);
        expect(
          drivers.single.scripts,
          contains('window.ObservantCodeMirror?.closeDocument();'),
        );

        await host.openDocument(
          documentId: 'note-2',
          sessionId: 'session-2',
          markdown: 'second',
        );
        await drivers.single.initializeDocument();
        await host.closeDocument();
        await host.dispose();

        expect(
          drivers.single.scripts,
          contains('window.ObservantCodeMirror?.disposeEditor();'),
        );
      },
    );

    test('bounds automatic recovery and allows an explicit Retry', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'safe copy',
      );
      await drivers.single.initializeDocument();

      drivers.single.failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));

      drivers[1].failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));
      expect(host.isReady, isFalse);

      await host.initialize();
      expect(drivers, hasLength(3));
      final retryPayload = await drivers[2].initializeDocument();
      expect(retryPayload['document'], 'safe copy');
      expect(host.isReady, isTrue);
    });
  });
}
