import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, ProcessInfo;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/note_log_service.dart';

import 'codemirror6_bridge_protocol.dart';
import 'codemirror6_lifecycle_diagnostics.dart';

/// Developer-only proof screen. It is intentionally not wired into production
/// note navigation and does not read or write the NotesRepository.
class CodeMirror6WebViewSpike extends StatefulWidget {
  const CodeMirror6WebViewSpike({super.key, this.mermaidQa = false});

  final bool mermaidQa;

  @override
  State<CodeMirror6WebViewSpike> createState() =>
      _CodeMirror6WebViewSpikeState();
}

class _CodeMirror6WebViewSpikeState extends State<CodeMirror6WebViewSpike>
    with WidgetsBindingObserver {
  // Keep the editor's bootstrap document deliberately small. The large
  // performance fixtures are created only after the WebView reports ready;
  // parsing a 250x48 GFM table during startup can starve the UI thread.
  String _buildStartupFixture() {
    if (widget.mermaidQa) {
      return '''
# P14.3 — Mermaid WebView QA

هذا نص عربي لاختبار اتجاه الكتابة من اليمين إلى اليسار داخل CodeMirror.
يجب أن يظهر المخطط التالي كمعاينة SVG فعلية، لا كسياج Markdown خام.

English paragraph: local Mermaid runtime, SVG isolation, and source preservation.

```mermaid
flowchart TD
    A[بداية الاختبار] --> B[تحميل Mermaid محلياً]
    B --> C[رسم مخطط آمن]
    C --> D[العودة إلى تحرير المصدر]
    D --> E[الحفاظ على النص الأصلي]
```

فقرة عربية بعد المخطط للتحقق من استمرار اتجاه RTL وعدم تأثر بقية المحرر.
''';
    }
    return '''
# P12 Table QA bootstrap

| State | Language | Symbol |
| --- | --- | --- |
| Ready | عربي | 🙂 |
| Empty cell |  | Preserved |

P12 performance fixtures load only after startup.
''';
  }

  static const _heartbeatTimeout = Duration(seconds: 4);

  final CodeMirrorLifecycleDiagnostics _lifecycle =
      CodeMirrorLifecycleDiagnostics();
  final Map<String, Completer<Map<String, dynamic>>> _pendingSnapshots = {};
  final Map<int, Stopwatch> _sessionStopwatches = {};

  late WebViewController _webView;
  late String _editorId;
  Timer? _heartbeatWatchdog;
  Timer? _startupWatchdog;

  late String _mirror;
  String _editorSessionId = 'codemirror-stress-session-1';
  bool _stressRunning = false;
  String? _stressStatus;
  Map<String, dynamic>? _stressReport;
  Completer<Map<String, dynamic>>? _pendingStressReport;
  String _status = 'Loading local editor assets…';
  String? _viewportLabel;
  String? _lastWebViewDiagnostic;
  String? _lastJavaScriptConsoleError;
  int _lastSequence = 0;
  int _selectionAnchor = 0;
  int _selectionHead = 0;
  int _fontSize = 16;
  int? _pageReadyMs;
  int? _editorReadyMs;
  int? _firstEditorReadyMs;
  int? _hostRssBytes;
  int? _jsHeapUsedBytes;
  int? _jsHeapTotalBytes;
  int _resumeSnapshotChecks = 0;
  int _resumeSnapshotFailures = 0;
  int _resumeSnapshotRecoveries = 0;
  bool _editorFocused = false;
  bool _ready = false;
  bool _recreating = false;
  bool _closeInProgress = false;
  bool _allowRoutePop = false;
  bool _forceMermaidRuntimeFailureNextSession = false;
  bool _mermaidFailureRequested = false;
  bool _mermaidQaExporting = false;
  String? _mermaidLogSessionId;
  Map<String, dynamic>? _mermaidQaReport;

  int get _sessionGeneration => _lifecycle.sessionGeneration;

  bool _isCurrentSession(int generation) =>
      _lifecycle.isCurrentSession(generation);

  void _logMermaidQaEvent(
    String event, {
    String level = 'info',
    Map<String, Object?> metadata = const <String, Object?>{},
    Object? error,
    StackTrace? stackTrace,
    int? durationMs,
  }) {
    if (!widget.mermaidQa) return;
    NoteLogService.instance.log(
      level: level,
      scope: 'codemirror.p14_3.mermaid_qa',
      event: event,
      error: error,
      stackTrace: stackTrace,
      sessionId: _mermaidLogSessionId ?? _editorSessionId,
      durationMs: durationMs,
      metadata: {
        'session_generation': _sessionGeneration,
        'editor_ready': _ready,
        'sequence': _lastSequence,
        ...metadata,
      },
    );
  }

  int _elapsedForSession(int generation) =>
      _sessionStopwatches[generation]?.elapsedMilliseconds ?? 0;

  Future<void> _startMermaidQaDiagnostics() async {
    if (!widget.mermaidQa) return;
    final logger = NoteLogService.instance;
    await logger.initialize();
    if (!mounted) return;
    _mermaidLogSessionId = logger.startSession(
      scope: 'codemirror.p14_3.mermaid_qa',
    );
    _logMermaidQaEvent('mermaid_qa_session_started');
  }

  @override
  void initState() {
    super.initState();
    _mirror = _buildStartupFixture();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) didChangeMetrics();
    });
    unawaited(_startMermaidQaDiagnostics());
    unawaited(_startWebViewSession());
    _heartbeatWatchdog = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkHeartbeat(),
    );
  }

  Future<void> _startWebViewSession() async {
    final generation = _lifecycle.beginSession();
    _startupWatchdog?.cancel();
    _startupWatchdog = Timer(const Duration(seconds: 20), () {
      if (!mounted || !_isCurrentSession(generation) || _ready) return;
      unawaited(_captureStartupDiagnostics(generation));
      _logMermaidQaEvent(
        'webview_startup_timeout',
        level: 'error',
        metadata: {'timeout_ms': 20000},
      );
      setState(() {
        _status = 'WebView startup timed out after 20 seconds; CodeMirror did not become ready.';
      });
    });
    final controller = WebViewController();
    final editorId =
        'spike-${DateTime.now().microsecondsSinceEpoch}-$generation';
    _editorSessionId = 'codemirror-stress-session-$generation';
    _logMermaidQaEvent(
      'webview_session_starting',
      metadata: {'session_id': _editorSessionId},
    );
    _sessionStopwatches.removeWhere((key, _) => key < generation);
    final stopwatch = Stopwatch()..start();
    _sessionStopwatches[generation] = stopwatch;

    if (generation == 1) {
      _webView = controller;
      _editorId = editorId;
    } else {
      _retirePendingSnapshots();
      setState(() {
        _webView = controller;
        _editorId = editorId;
        _ready = false;
        _recreating = false;
        _pageReadyMs = null;
        _editorReadyMs = null;
        _hostRssBytes = null;
        _jsHeapUsedBytes = null;
        _jsHeapTotalBytes = null;
        _selectionAnchor = 0;
        _selectionHead = 0;
        _editorFocused = false;
        _status = 'Opening fresh WebView session #$generation…';
      });
      // Updating the key removes the old WebViewWidget/platform view before
      // the new controller is configured and loaded.
      await WidgetsBinding.instance.endOfFrame;
      if (!_isCurrentSession(generation) || !mounted) return;
    }

    try {
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted || !_isCurrentSession(generation)) return;
            setState(() {
              _lastWebViewDiagnostic = 'Main frame started: $url';
            });
            _logMermaidQaEvent('webview_main_frame_started');
          },
          onPageFinished: (url) {
            if (!mounted || !_isCurrentSession(generation)) return;
            setState(() {
              _lastWebViewDiagnostic = 'Main frame finished: $url';
              if (!_ready)
                _status =
                    'HTML loaded; checking CodeMirror JavaScript startup…';
            });
            _logMermaidQaEvent('webview_main_frame_finished');
            unawaited(_captureStartupDiagnostics(generation));
          },
          onWebResourceError: (error) {
            if (!mounted || !_isCurrentSession(generation)) return;
            final detail =
                'Resource error ${error.errorCode} '
                '(${error.errorType}): ${error.description}; '
                'mainFrame=${error.isForMainFrame}; url=${error.url}';
            setState(() => _lastWebViewDiagnostic = detail);
            _logMermaidQaEvent(
              'web_resource_error',
              level: 'error',
              metadata: {
                'error_code': error.errorCode,
                'error_type': error.errorType.toString(),
                'main_frame': error.isForMainFrame,
                'url': error.url,
                'description': error.description.length > 300
                    ? error.description.substring(0, 300)
                    : error.description,
              },
            );
            NoteLogService.instance.log(
              level: 'error',
              scope: 'codemirror.webview',
              event: 'web_resource_error',
              metadata: {
                'errorCode': error.errorCode,
                'errorType': error.errorType.toString(),
                'mainFrame': error.isForMainFrame,
                'description': error.description.length > 300
                    ? error.description.substring(0, 300)
                    : error.description,
              },
            );
          },
          onHttpError: (error) {
            if (!mounted || !_isCurrentSession(generation)) return;
            setState(
              () => _lastWebViewDiagnostic =
                  'HTTP error ${error.response?.statusCode}: ${error.request?.uri}',
            );
            _logMermaidQaEvent(
              'webview_http_error',
              level: 'error',
              metadata: {
                'status_code': error.response?.statusCode,
                'request_uri': error.request?.uri.toString(),
              },
            );
          },
        ),
      );
      if (!_isCurrentSession(generation)) return;

      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!_isCurrentSession(generation)) return;

      await controller.setBackgroundColor(const Color(0x00000000));
      if (!_isCurrentSession(generation)) return;

      await controller.addJavaScriptChannel(
        'ObservantBridge',
        onMessageReceived: (message) =>
            _onJavaScriptMessage(message, generation),
      );
      if (!_isCurrentSession(generation)) return;

      await controller.setOnConsoleMessage((message) {
        final isError = message.level.toString().toLowerCase().contains(
          'error',
        );
        final detail = message.message.length > 700
            ? message.message.substring(0, 700)
            : message.message;
        if (isError && mounted && _isCurrentSession(generation)) {
          setState(() => _lastJavaScriptConsoleError = detail);
        }
        NoteLogService.instance.log(
          level: isError ? 'error' : 'warning',
          scope: 'codemirror.webview',
          event: 'javascript_console_message',
          metadata: {'level': message.level.toString(), 'message': detail},
        );
      });
      if (!_isCurrentSession(generation)) return;

      await controller.loadFlutterAsset(
        'assets/notes_editor/codemirror6/index.html',
      );
      if (!_isCurrentSession(generation) || !mounted) return;
      setState(() {
        _status = 'Local WebView page loaded; waiting for CodeMirror…';
      });
    } catch (error, stackTrace) {
      _logMermaidQaEvent(
        'webview_session_load_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      if (!_isCurrentSession(generation) || !mounted) return;
      setState(() {
        _status = 'WebView session #$generation failed to load: $error';
      });
    }
  }

  Future<void> _captureStartupDiagnostics(int generation) async {
    if (!mounted || !_isCurrentSession(generation)) return;
    try {
      final result = await _webView.runJavaScriptReturningResult('''
        JSON.stringify({
          readyState: document.readyState,
          url: location.href,
          origin: location.origin,
          bridge: typeof window.ObservantBridge,
          runtime: typeof window.ObservantCodeMirror,
          protocolVersion: window.ObservantCodeMirrorProtocolVersion ?? null,
          buildFingerprint: window.ObservantCodeMirrorBuildFingerprint ?? null,
          scripts: Array.from(document.scripts).map((script) => ({
            type: script.type,
            src: script.src,
            async: script.async,
            defer: script.defer
          })),
          resources: performance.getEntriesByType('resource')
            .filter((entry) => /editor\\.bundle|dart-language|editor\\.css/.test(entry.name))
            .map((entry) => ({name: entry.name, duration: Math.round(entry.duration), transferSize: entry.transferSize ?? null}))
        })
      ''');
      if (!mounted || !_isCurrentSession(generation)) return;
      _logMermaidQaEvent(
        'webview_startup_probe_completed',
        metadata: {'probe_result_length': result.toString().length},
      );
      setState(() {
        _lastWebViewDiagnostic = 'Startup probe: $result';
      });
    } catch (error, stackTrace) {
      _logMermaidQaEvent(
        'webview_startup_probe_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      if (!mounted || !_isCurrentSession(generation)) return;
      setState(() {
        _lastWebViewDiagnostic = 'Startup probe failed: $error';
      });
    }
  }

  void _onJavaScriptMessage(JavaScriptMessage message, int generation) {
    if (!_isCurrentSession(generation)) {
      _lifecycle.recordStaleMessage();
      if (mounted) setState(() {});
      return;
    }

    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map<String, dynamic> || decoded['protocolVersion'] != 1) {
        throw const FormatException('invalid_protocol_message');
      }

      switch (decoded['type']) {
        case 'ready':
          _logMermaidQaEvent('bridge_page_ready');
          if (_pageReadyMs == null) {
            setState(() {
              _pageReadyMs = _elapsedForSession(generation);
              _status = 'WebView page ready; initializing CodeMirror…';
            });
          }
          unawaited(_initializeEditor(generation));
          break;
        case 'initialized':
          if (decoded['editorId'] != _editorId) {
            throw const FormatException('initialized_editor_mismatch');
          }
          _startupWatchdog?.cancel();
          _startupWatchdog = null;
          final jsHeapUsed = decoded['jsHeapUsedBytes'];
          final jsHeapTotal = decoded['jsHeapTotalBytes'];
          final editorReadyMs = _elapsedForSession(generation);
          int? hostRssBytes;
          try {
            hostRssBytes = ProcessInfo.currentRss;
          } catch (_) {
            // Keep the host memory field unavailable on unsupported runtimes.
          }
          _logMermaidQaEvent(
            'codemirror_editor_initialized',
            durationMs: editorReadyMs,
            metadata: {
              'page_ready_ms': _pageReadyMs,
              'editor_ready_ms': editorReadyMs,
              'host_rss_bytes': hostRssBytes,
              'js_heap_used_bytes': jsHeapUsed is int ? jsHeapUsed : null,
              'js_heap_total_bytes': jsHeapTotal is int ? jsHeapTotal : null,
            },
          );
          setState(() {
            _ready = true;
            _editorReadyMs = editorReadyMs;
            _firstEditorReadyMs ??= editorReadyMs;
            _hostRssBytes = hostRssBytes;
            _jsHeapUsedBytes = jsHeapUsed is int ? jsHeapUsed : null;
            _jsHeapTotalBytes = jsHeapTotal is int ? jsHeapTotal : null;
            _status = 'CodeMirror session #$generation initialized.';
          });
          break;
        case 'heartbeat':
          _lifecycle.recordHeartbeat(DateTime.now());
          break;
        case 'selection':
          final selection = CodeMirrorSelectionSnapshot.decode(message.message);
          if (selection.editorId != _editorId) {
            throw const FormatException('selection_editor_mismatch');
          }
          setState(() {
            _selectionAnchor = selection.anchor;
            _selectionHead = selection.head;
            _editorFocused = selection.hasFocus;
          });
          break;
        case 'change':
          final batch = CodeMirrorChangeBatch.decode(message.message);
          if (batch.editorId != _editorId ||
              batch.sequence != _lastSequence + 1 ||
              batch.baseRevision != _lastSequence) {
            unawaited(_requestSnapshot());
            return;
          }
          final nextSource = batch.applyTo(_mirror);
          setState(() {
            _mirror = nextSource;
            _lastSequence = batch.sequence;
            _status = 'Bridge synchronized at sequence $_lastSequence.';
          });
          break;
        case 'snapshot':
          _handleSnapshot(decoded);
          break;
        case 'error':
          _logMermaidQaEvent(
            'javascript_bridge_error',
            level: 'error',
            metadata: {'code': decoded['code']?.toString() ?? 'unknown'},
          );
          NoteLogService.instance.log(
            level: 'error',
            scope: 'codemirror.webview',
            event: 'javascript_bridge_error',
            metadata: {'code': decoded['code']?.toString() ?? 'unknown'},
          );
          setState(() => _status = 'JavaScript error: ${decoded['code']}');
          break;
        case 'tableAcceptanceReport':
        case 'stressReport':
          final report = decoded['report'];
          final pending = _pendingStressReport;
          if (report is Map<String, dynamic> &&
              pending != null &&
              !pending.isCompleted) {
            pending.complete(report);
          }
          break;
        default:
          throw const FormatException('unknown_message_type');
      }
    } catch (error) {
      if (!mounted || !_isCurrentSession(generation)) return;
      setState(() => _status = 'Bridge rejected a message: $error');
    }
  }

  void _handleSnapshot(Map<String, dynamic> decoded) {
    final requestId = decoded['requestId'];
    final sequence = decoded['sequence'];
    final document = decoded['document'];
    if (decoded['editorId'] != _editorId ||
        requestId is! String ||
        sequence is! int ||
        document is! String ||
        sequence < _lastSequence) {
      throw const FormatException('invalid_or_stale_snapshot');
    }

    final completer = _pendingSnapshots.remove(requestId);
    if (completer == null) return;

    setState(() {
      _mirror = document;
      _lastSequence = sequence;
      _status = 'Snapshot reconciled at sequence $_lastSequence.';
    });
    if (!completer.isCompleted) completer.complete(decoded);
  }

  Future<void> _initializeEditor(int generation) async {
    if (!_isCurrentSession(generation)) return;
    final controller = _webView;
    final payload = jsonEncode({
      'editorId': _editorId,
      'documentId': 'codemirror-stress-document',
      'sessionId': _editorSessionId,
      'document': _mirror,
      'revision': _lastSequence,
    });
    try {
      if (widget.mermaidQa && _forceMermaidRuntimeFailureNextSession) {
        _forceMermaidRuntimeFailureNextSession = false;
        await controller.runJavaScript(
          'window.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__ = true;',
        );
        if (!_isCurrentSession(generation)) return;
      }
      await controller.runJavaScript(
        'window.ObservantCodeMirror.initialize($payload);',
      );
    } catch (error) {
      if (!_isCurrentSession(generation) || !mounted) return;
      _startupWatchdog?.cancel();
      _startupWatchdog = null;
      setState(() => _status = 'CodeMirror initialization failed: $error');
    }
  }

  Future<Map<String, dynamic>?> _requestSnapshot({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!_ready) return null;

    final generation = _sessionGeneration;
    final requestId = 'host-snapshot-${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingSnapshots[requestId] = completer;

    try {
      await _webView.runJavaScript(
        'window.ObservantCodeMirror.requestSnapshot('
        '${jsonEncode(requestId)}, '
        '${jsonEncode('codemirror-stress-document')}, '
        '${jsonEncode(_editorSessionId)});',
      );
      if (!_isCurrentSession(generation)) return null;
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _pendingSnapshots.remove(requestId);
      return null;
    } catch (error) {
      _pendingSnapshots.remove(requestId);
      if (_isCurrentSession(generation) && mounted) {
        setState(() => _status = 'Snapshot request failed: $error');
      }
      return null;
    } finally {
      _pendingSnapshots.remove(requestId);
    }
  }

  void _retirePendingSnapshots() {
    final pending = _pendingSnapshots.values.toList(growable: false);
    _pendingSnapshots.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.complete(<String, dynamic>{});
    }
  }

  Future<void> _recreateWebView({bool failMermaidRuntime = false}) async {
    if (!_ready || _recreating || _closeInProgress) return;
    final previousGeneration = _sessionGeneration;

    setState(() {
      _recreating = true;
      _status = 'Taking a final snapshot before WebView recreation…';
    });
    final snapshot = await _requestSnapshot(
      timeout: const Duration(seconds: 5),
    );
    if (!_isCurrentSession(previousGeneration) || !mounted) return;

    if (snapshot == null || snapshot['document'] is! String) {
      setState(() {
        _recreating = false;
        _status = 'WebView recreation aborted: the old session did not answer.';
      });
      return;
    }

    if (widget.mermaidQa) {
      _forceMermaidRuntimeFailureNextSession = failMermaidRuntime;
      _mermaidFailureRequested = failMermaidRuntime;
      if (mounted) {
        setState(() {
          _stressStatus = failMermaidRuntime
              ? 'جارٍ إعادة فتح WebView مع فشل محلي متعمد لطلب Mermaid…'
              : null;
        });
      }
    }
    await _startWebViewSession();
  }

  Future<void> _inspectMermaidPreview() async {
    if (!widget.mermaidQa || !_ready) return;
    final inspectionStopwatch = Stopwatch()..start();
    _logMermaidQaEvent('mermaid_preview_inspection_started');
    setState(() {
      _stressRunning = true;
      _stressStatus = 'جارٍ فحص حالة Mermaid وSVG والمصدر…';
      _mermaidQaReport = null;
    });
    try {
      const probeScript = r'''
        (() => {
          const widget = document.querySelector('.cm-observant-mermaid-widget');
          const svg = widget?.shadowRoot?.querySelector('svg') ?? null;
          const arabicLine = Array.from(document.querySelectorAll('.cm-line'))
            .find(line => /[\u0600-\u06FF]/.test(line.textContent || ''));
          return JSON.stringify({
            state: widget?.getAttribute('data-observant-mermaid-state') ?? null,
            runtimeState: document.querySelector('.cm-editor')
              ?.getAttribute('data-observant-mermaid-runtime') ?? null,
            svgPresent: Boolean(svg),
            svgInShadowRoot: Boolean(svg && widget?.shadowRoot &&
              svg.getRootNode() === widget.shadowRoot),
            noSvgInDocumentTree: document.querySelector('svg') === null,
            editorPresent: Boolean(document.querySelector('.cm-editor')),
            editorTextLength: document.querySelector('.cm-content')?.textContent?.length ?? 0,
            mermaidFenceCount: (document.querySelector('.cm-content')?.textContent || '')
              .match(/```\s*mermaid\b/gi)?.length ?? 0,
            mermaidWidgetCount: document.querySelectorAll('.cm-observant-mermaid-widget').length,
            widgetStateCounts: Array.from(document.querySelectorAll('.cm-observant-mermaid-widget'))
              .reduce((counts, item) => {
                const state = item.getAttribute('data-observant-mermaid-state') || 'missing';
                counts[state] = (counts[state] || 0) + 1;
                return counts;
              }, {}),
            svgContainsArabic: Boolean(svg &&
              /[\u0600-\u06FF]/.test(svg.textContent || '')),
            arabicLineDirection: arabicLine
              ? getComputedStyle(arabicLine).direction
              : null,
            fallbackSourceVisible: Boolean(widget &&
              (widget.textContent || '').includes('flowchart TD') &&
              (widget.textContent || '').includes('بداية الاختبار')),
          });
        })()
      ''';
      final expectedState = _mermaidFailureRequested ? 'fallback' : 'rendered';
      dynamic decoded = <String, dynamic>{};
      for (var attempt = 0; attempt < 40; attempt++) {
        final raw = await _webView.runJavaScriptReturningResult(probeScript);
        decoded = jsonDecode(raw.toString());
        if (decoded is String) decoded = jsonDecode(decoded);
        if (decoded is Map<String, dynamic> &&
            decoded['state'] == expectedState) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('invalid_mermaid_qa_probe');
      }
      final snapshot = await _requestSnapshot(
        timeout: const Duration(seconds: 5),
      );
      final sourcePreserved =
          snapshot != null &&
          snapshot['document'] == _mirror &&
          (snapshot['document'] as String).contains('flowchart TD');
      final stateMatches = decoded['state'] == expectedState;
      final runtimeMatches =
          decoded['runtimeState'] ==
          (_mermaidFailureRequested ? 'unavailable' : 'ready');
      final rtlMatches = decoded['arabicLineDirection'] == 'rtl';
      final visualChecks = _mermaidFailureRequested
          ? decoded['fallbackSourceVisible'] == true &&
                decoded['svgPresent'] == false
          : decoded['svgPresent'] == true &&
                decoded['svgInShadowRoot'] == true &&
                decoded['noSvgInDocumentTree'] == true &&
                decoded['svgContainsArabic'] == true;
      final passed =
          sourcePreserved &&
          stateMatches &&
          runtimeMatches &&
          rtlMatches &&
          visualChecks;
      inspectionStopwatch.stop();
      final report = <String, dynamic>{
        'schema_version': 1,
        'generated_at': DateTime.now().toUtc().toIso8601String(),
        'suite': 'P14.3 Mermaid WebView rendering and security QA',
        'outcome': passed ? 'PASS' : 'CHECK',
        'expected_state': expectedState,
        'observed': decoded,
        'checks': {
          'source_preserved': sourcePreserved,
          'state_matches': stateMatches,
          'runtime_matches': runtimeMatches,
          'rtl_matches': rtlMatches,
          'visual_checks': visualChecks,
        },
        'timing': {
          'inspection_duration_ms': inspectionStopwatch.elapsedMilliseconds,
          'page_ready_ms': _pageReadyMs,
          'editor_ready_ms': _editorReadyMs,
        },
        'session': {
          'generation': _sessionGeneration,
          'editor_session_id': _editorSessionId,
          'sequence': _lastSequence,
          'mirror_length': _mirror.length,
        },
        'runtime_diagnostics': {
          'webview': _lastWebViewDiagnostic,
          'javascript_console_error': _lastJavaScriptConsoleError,
        },
        'lifecycle': {
          'recreations': _lifecycle.webViewRecreations,
          'background_transitions': _lifecycle.backgroundTransitions,
          'resume_transitions': _lifecycle.resumeTransitions,
          'resume_snapshot_checks': _resumeSnapshotChecks,
          'resume_snapshot_failures': _resumeSnapshotFailures,
          'resume_snapshot_recoveries': _resumeSnapshotRecoveries,
          'viewport_changes': _lifecycle.viewportChanges,
          'maximum_heartbeat_gap_ms': _lifecycle.maximumHeartbeatGapMs,
          'suspected_stalls': _lifecycle.suspectedStalls,
          'stale_messages': _lifecycle.staleMessages,
        },
      };
      _logMermaidQaEvent(
        'mermaid_preview_inspection_completed',
        level: passed ? 'info' : 'warning',
        durationMs: inspectionStopwatch.elapsedMilliseconds,
        metadata: {
          'outcome': passed ? 'PASS' : 'CHECK',
          'expected_state': expectedState,
          'observed_state': decoded['state'],
          'runtime_state': decoded['runtimeState'],
          'mermaid_fence_count': decoded['mermaidFenceCount'],
          'mermaid_widget_count': decoded['mermaidWidgetCount'],
          'source_preserved': sourcePreserved,
          'rtl_matches': rtlMatches,
        },
      );
      if (!mounted) return;
      setState(() {
        _mermaidQaReport = report;
        _stressStatus =
            '${passed ? 'PASS' : 'CHECK'} — '
            'state=${decoded['state']}, runtime=${decoded['runtimeState']}, '
            'RTL=${decoded['arabicLineDirection']}, '
            'SVG-shadow=${decoded['svgInShadowRoot']}, '
            'Arabic-SVG=${decoded['svgContainsArabic']}, '
            'source-preserved=$sourcePreserved';
      });
    } catch (error, stackTrace) {
      inspectionStopwatch.stop();
      _logMermaidQaEvent(
        'mermaid_preview_inspection_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        durationMs: inspectionStopwatch.elapsedMilliseconds,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      if (!mounted) return;
      setState(() {
        _stressStatus = 'فشل فحص Mermaid: ${error.runtimeType}';
        _mermaidQaReport = {
          'schema_version': 1,
          'generated_at': DateTime.now().toUtc().toIso8601String(),
          'suite': 'P14.3 Mermaid WebView rendering and security QA',
          'outcome': 'ERROR',
          'error_type': error.runtimeType.toString(),
          'timing': {
            'inspection_duration_ms': inspectionStopwatch.elapsedMilliseconds,
          },
          'session': {
            'generation': _sessionGeneration,
            'editor_session_id': _editorSessionId,
            'sequence': _lastSequence,
            'mirror_length': _mirror.length,
          },
          'runtime_diagnostics': {
            'webview': _lastWebViewDiagnostic,
            'javascript_console_error': _lastJavaScriptConsoleError,
          },
        };
      });
    } finally {
      if (mounted) setState(() => _stressRunning = false);
    }
  }

  Future<void> _verifyAfterResume(int generation) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!_isCurrentSession(generation) || !mounted) return;

    if (!_ready) {
      setState(() {
        _resumeSnapshotChecks += 1;
        _resumeSnapshotFailures += 1;
        _status = 'Resume check failed: CodeMirror was not ready.';
      });
      return;
    }

    final previousSequence = _lastSequence;
    final snapshot = await _requestSnapshot(
      timeout: const Duration(seconds: 5),
    );
    if (!_isCurrentSession(generation) || !mounted) return;

    final passed =
        snapshot != null &&
        snapshot['document'] is String &&
        snapshot['sequence'] is int &&
        (snapshot['sequence'] as int) >= previousSequence;

    setState(() {
      _resumeSnapshotChecks += 1;
      if (!passed) {
        _resumeSnapshotFailures += 1;
        _status =
            'Resume check failed: WebView snapshot timed out or regressed.';
      } else {
        if ((snapshot['sequence'] as int) > previousSequence) {
          _resumeSnapshotRecoveries += 1;
        }
        _status = 'Resume check passed at sequence ${snapshot['sequence']}.';
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _lifecycle.recordBackgrounded();
      if (mounted) {
        setState(() => _status = 'App entered background ($state).');
      }
      return;
    }

    if (state == AppLifecycleState.resumed && _lifecycle.recordResumed()) {
      if (mounted) {
        setState(() {
          _status = 'App resumed; checking the current WebView session…';
        });
      }
      unawaited(_verifyAfterResume(_sessionGeneration));
    }
  }

  @override
  void didChangeMetrics() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;

    final view = views.first;
    final ratio = view.devicePixelRatio;
    if (ratio <= 0) return;
    final width = (view.physicalSize.width / ratio).round();
    final height = (view.physicalSize.height / ratio).round();
    final label = '${width}x${height}@${ratio.toStringAsFixed(2)}';

    final changed = _lifecycle.recordViewport(label);
    if (!mounted) return;
    setState(() {
      _viewportLabel = label;
      if (changed) _status = 'Window metrics changed: $label.';
    });
  }

  void _checkHeartbeat() {
    if (!_ready || _lifecycle.isBackgrounded || !mounted) return;
    if (_lifecycle.detectStall(DateTime.now(), _heartbeatTimeout)) {
      setState(() {
        _status = 'Possible foreground WebView/UI stall detected; verify responsiveness.';
      });
    }
  }

  Future<void> _invokeEditorAction(String action) async {
    const allowedActions = {'selectAll', 'focusEditor', 'blurEditor'};
    if (!_ready || !allowedActions.contains(action)) return;
    try {
      await _webView.runJavaScript('window.ObservantCodeMirror.$action();');
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = 'Editor action failed: $error');
    }
  }

  Future<void> _changeFontSize(int delta) async {
    final nextSize = (_fontSize + delta).clamp(14, 32).toInt();
    if (!_ready || nextSize == _fontSize) return;
    try {
      await _webView.runJavaScript(
        'window.ObservantCodeMirror.setFontSize($nextSize);',
      );
      if (!mounted) return;
      setState(() => _fontSize = nextSize);
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = 'Font scaling failed: $error');
    }
  }

  String _memoryValue(int? bytes) => bytes == null
      ? 'N/A'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';

  Future<void> _runStressSuite() async {
    if (!_ready || _stressRunning || _closeInProgress) return;
    final logger = NoteLogService.instance;
    setState(() {
      _stressRunning = true;
      _stressStatus = 'جارٍ تهيئة سجل التشخيص والتحقق من المستند المرجعي…';
      _stressReport = null;
    });
    // Keep the screen safe when opened from any future route, not only the
    // standalone QA entrypoint.
    await logger.initialize();
    final sessionId = logger.startSession(scope: 'codemirror.p12.table_qa');
    final span = logger.beginSpan(
      scope: 'codemirror.p12.table_qa',
      operation: 'codemirror_p12_table_acceptance_suite',
      sessionId: sessionId,
      metadata: {
        'fixture_rows': 250,
        'fixture_columns': 48,
        'expected_performance_fixtures': 4,
        'warmup_samples_per_fixture': 2,
        'measured_samples_per_fixture': 9,
      },
    );
    try {
      final baseline = await _requestSnapshot(
        timeout: const Duration(seconds: 10),
      );
      if (baseline == null || baseline['document'] != _mirror) {
        throw StateError('baseline_snapshot_mismatch');
      }
      final pending = Completer<Map<String, dynamic>>();
      _pendingStressReport = pending;
      await _webView.runJavaScript(
        'window.ObservantCodeMirror.runTableAcceptanceSuite();',
      );
      final rawReport = await pending.future.timeout(
        const Duration(seconds: 120),
      );
      _pendingStressReport = null;

      final finalSnapshot = await _requestSnapshot(
        timeout: const Duration(seconds: 10),
      );
      final sourceRestored =
          finalSnapshot != null &&
          finalSnapshot['document'] == baseline['document'] &&
          finalSnapshot['sequence'] == baseline['sequence'];
      final tableProbes = rawReport['tableProbes'];
      final cases = rawReport['cases'];
      final performanceSamplesComplete =
          tableProbes is List &&
          tableProbes.length == 4 &&
          tableProbes.every((item) {
            if (item is! Map) return false;
            final performance = item['performance'];
            if (performance is! Map) return false;
            final preview = performance['preview'];
            final reveal = performance['sourceReveal'];
            return performance['sampleCount'] == 9 &&
                preview is Map &&
                preview['frameMsP95'] is num &&
                reveal is Map &&
                reveal['frameMsP95'] is num;
          });
      final caseCount = cases is List ? cases.length : 0;
      final failedCases = cases is List
          ? cases
                .where((item) => item is Map && item['status'] != 'PASS')
                .length
          : caseCount;
      final tableCount = tableProbes is List ? tableProbes.length : 0;
      final passed =
          rawReport['passed'] == true &&
          rawReport['supported'] == true &&
          caseCount >= 10 &&
          failedCases == 0 &&
          tableCount == 4 &&
          performanceSamplesComplete &&
          sourceRestored;
      final summary = <String, dynamic>{
        'passed': passed,
        'fixture_rows': 250,
        'fixture_columns': 48,
        'fixture_characters': (baseline['document'] as String).length,
        'test_case_count': caseCount,
        'failed_case_count': failedCases,
        'table_probe_count': tableCount,
        'performance_warmup_samples_per_fixture': 2,
        'performance_measured_samples_per_fixture': 9,
        'performance_samples_complete': performanceSamplesComplete,
        'performance_by_fixture': tableProbes is List
            ? tableProbes.whereType<Map>().map((item) {
                final performance = item['performance'];
                if (performance is! Map) return <String, Object?>{};
                final preview = performance['preview'];
                final reveal = performance['sourceReveal'];
                final parse = performance['parseAndProbe'];
                return <String, Object?>{
                  'name': item['name'],
                  'rows': item['rows'],
                  'columns': item['columns'],
                  'sample_count': performance['sampleCount'],
                  'parse_p50_ms': parse is Map ? parse['p50'] : null,
                  'parse_p95_ms': parse is Map ? parse['p95'] : null,
                  'preview_p50_ms': preview is Map
                      ? preview['frameMsP50']
                      : null,
                  'preview_p95_ms': preview is Map
                      ? preview['frameMsP95']
                      : null,
                  'source_reveal_p50_ms': reveal is Map
                      ? reveal['frameMsP50']
                      : null,
                  'source_reveal_p95_ms': reveal is Map
                      ? reveal['frameMsP95']
                      : null,
                  'dom_node_count_p50': performance['domNodeCountP50'],
                  'js_heap_used_bytes_p50': performance['jsHeapUsedBytesP50'],
                  'js_heap_measurement_supported':
                      performance['jsHeapMeasurementSupported'],
                };
              }).toList()
            : <Map<String, Object?>>[],
        'js_heap_measurement': 'Point-in-time performance.memory samples; not a retained-size or peak-memory measurement.',
        'source_restored_exactly': sourceRestored,
        'host_rss_at_editor_ready_bytes': _hostRssBytes,
        'js_heap_used_bytes': _jsHeapUsedBytes,
        'viewport': _viewportLabel,
        'build_mode': 'qa_debug',
        'performance_timing_semantics': 'Repeated selection-to-next-animation-frame latency; not isolated paint duration or end-to-end keypress latency.',
      };
      final completeReport = <String, dynamic>{
        ...rawReport,
        'summary': summary,
        'completed_at_utc': DateTime.now().toUtc().toIso8601String(),
        'editor_session': _editorSessionId,
      };
      logger.log(
        level: passed ? 'info' : 'error',
        scope: 'codemirror.p12.table_qa',
        event: 'codemirror_p12_table_acceptance_suite_completed',
        sessionId: sessionId,
        metadata: summary,
      );
      if (passed) {
        span.succeed(metadata: summary);
      } else {
        span.fail(
          StateError('codemirror_stress_assertion_failed'),
          StackTrace.current,
          metadata: summary,
        );
      }
      logger.endSession(
        sessionId,
        result: passed ? 'passed' : 'failed',
        scope: 'codemirror.p12.table_qa',
      );
      if (!mounted) return;
      setState(() {
        _stressReport = completeReport;
        _stressStatus = passed
            ? 'اكتملت الاختبارات بنجاح، وتمت استعادة المستند دون تغيير.'
            : 'اكتملت الجولة مع إخفاقات؛ راجع التقرير والسجلات.';
      });
    } catch (error, stackTrace) {
      logger.log(
        level: 'error',
        scope: 'codemirror.p12.table_qa',
        event: 'codemirror_p12_table_acceptance_suite_failed',
        sessionId: sessionId,
        error: error,
        stackTrace: stackTrace,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      span.fail(error, stackTrace);
      logger.endSession(
        sessionId,
        result: 'failed',
        scope: 'codemirror.p12.table_qa',
      );
      if (mounted) {
        setState(() {
          _stressStatus = 'فشل الاختبار: ' + error.runtimeType.toString();
          _stressReport = {
            'summary': {
              'passed': false,
              'error_type': error.runtimeType.toString(),
            },
          };
        });
      }
    } finally {
      _pendingStressReport = null;
      if (mounted) setState(() => _stressRunning = false);
    }
  }

  Future<void> _shareStressReport() async {
    final report = _stressReport;
    if (report == null) return;
    try {
      final files = <XFile>[];
      final logFile = await NoteLogService.instance.getLogFileForExport();
      if (logFile != null) files.add(XFile(logFile.path));
      final directory = await getTemporaryDirectory();
      final reportFile = File(
        directory.path +
            '/codemirror-p12-table-acceptance-report-' +
            DateTime.now().microsecondsSinceEpoch.toString() +
            '.json',
      );
      await reportFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true,
      );
      files.add(XFile(reportFile.path));
      await Share.shareXFiles(
        files,
        text: 'Observant P12 CodeMirror table acceptance report and diagnostics logs',
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.log(
        level: 'error',
        scope: 'codemirror.p12.table_qa',
        event: 'codemirror_p12_table_report_export_failed',
        error: error,
        stackTrace: stackTrace,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      if (mounted)
        setState(() => _stressStatus = 'تعذر تصدير التقرير والسجلات.');
    }
  }

  Future<void> _shareMermaidQaReport() async {
    if (!widget.mermaidQa || _mermaidQaExporting) return;
    setState(() => _mermaidQaExporting = true);
    try {
      final logger = NoteLogService.instance;
      await logger.initialize();
      _logMermaidQaEvent('mermaid_qa_diagnostic_export_started');
      final logFile = await logger.getLogFileForExport();
      final directory = await getTemporaryDirectory();
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final reportFile = File(
        '${directory.path}/codemirror-p14-3-mermaid-qa-$stamp.json',
      );
      final report = <String, dynamic>{
        'schema_version': 1,
        'generated_at': DateTime.now().toUtc().toIso8601String(),
        'suite': 'P14.3 Mermaid WebView rendering and security QA',
        'status': _stressStatus,
        'last_check': _mermaidQaReport,
        'session': {
          'generation': _sessionGeneration,
          'editor_session_id': _editorSessionId,
          'ready': _ready,
          'page_ready_ms': _pageReadyMs,
          'editor_ready_ms': _editorReadyMs,
          'sequence': _lastSequence,
          'mirror_length': _mirror.length,
        },
        'webview': {
          'last_diagnostic': _lastWebViewDiagnostic,
          'last_javascript_console_error': _lastJavaScriptConsoleError,
        },
        'lifecycle': {
          'recreations': _lifecycle.webViewRecreations,
          'background_transitions': _lifecycle.backgroundTransitions,
          'resume_transitions': _lifecycle.resumeTransitions,
          'resume_snapshot_checks': _resumeSnapshotChecks,
          'resume_snapshot_failures': _resumeSnapshotFailures,
          'resume_snapshot_recoveries': _resumeSnapshotRecoveries,
          'viewport_changes': _lifecycle.viewportChanges,
          'maximum_heartbeat_gap_ms': _lifecycle.maximumHeartbeatGapMs,
          'suspected_stalls': _lifecycle.suspectedStalls,
          'stale_messages': _lifecycle.staleMessages,
        },
        'memory': {
          'host_rss_bytes': _hostRssBytes,
          'javascript_heap_used_bytes': _jsHeapUsedBytes,
          'javascript_heap_total_bytes': _jsHeapTotalBytes,
        },
        'privacy': {
          'document_source_included': false,
          'note_content_included': false,
          'logs_are_sanitized_jsonl': true,
        },
      };
      await reportFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true,
      );
      final files = <XFile>[XFile(reportFile.path)];
      if (logFile != null) files.add(XFile(logFile.path));
      _logMermaidQaEvent(
        'mermaid_qa_diagnostic_export_completed',
        metadata: {'report_included': true, 'log_included': logFile != null},
      );
      await Share.shareXFiles(
        files,
        text:
            'Observant P14.3 Mermaid QA report and sanitized diagnostics logs',
      );
    } catch (error, stackTrace) {
      _logMermaidQaEvent(
        'mermaid_qa_diagnostic_export_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {'error_type': error.runtimeType.toString()},
      );
      if (mounted) {
        setState(() => _stressStatus = 'تعذر تصدير تقرير التشخيص والسجلات.');
      }
    } finally {
      if (mounted) setState(() => _mermaidQaExporting = false);
    }
  }

  Future<void> _verifyAndClose() async {
    if (_closeInProgress || _allowRoutePop) return;
    final statusBeforeClose = _status;
    setState(() {
      _closeInProgress = true;
      _status = 'Taking final editor snapshot before closing…';
    });

    final generation = _sessionGeneration;
    final previousSequence = _lastSequence;
    final previousMirror = _mirror;
    final snapshot = await _requestSnapshot(
      timeout: const Duration(seconds: 5),
    );
    if (!mounted || !_isCurrentSession(generation)) return;

    final snapshotData = snapshot;
    final snapshotValid =
        snapshotData != null &&
        snapshotData['document'] is String &&
        snapshotData['sequence'] is int &&
        (snapshotData['sequence'] as int) >= previousSequence;
    final alreadySynchronized =
        snapshotData != null &&
        snapshotData['sequence'] == previousSequence &&
        snapshotData['document'] == previousMirror;
    late final String snapshotText;
    if (!snapshotValid) {
      snapshotText =
          'FAILED — no valid final snapshot was received within 5 seconds.';
    } else if (alreadySynchronized) {
      snapshotText = 'PASS — the Dart mirror already matched the editor.';
    } else {
      snapshotText =
          'RECOVERED — the final editor snapshot restored newer bridge data '
          'before the WebView was closed.';
    }

    final shouldClose = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('P01.4 — Final close check'),
        content: Text(
          '$snapshotText\n\n'
          'Session: #$generation\n'
          'Final sequence: ${snapshotData?['sequence'] ?? 'N/A'}\n'
          'Document length: ${(snapshotData?['document'] as String?)?.length ?? 'N/A'}\n\n'
          'This isolated spike does not persist to NotesRepository or SQLite.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Return to editor'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Close test screen'),
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (shouldClose == true) {
      setState(() => _allowRoutePop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.of(context).pop();
    } else {
      setState(() {
        _closeInProgress = false;
        _status = snapshotValid
            ? 'Returned to the editor after the final snapshot check.'
            : 'Returned to editor, but CodeMirror was not ready. Previous status: $statusBeforeClose';
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final diagnosticSessionId = _mermaidLogSessionId;
    if (diagnosticSessionId != null) {
      NoteLogService.instance.endSession(
        diagnosticSessionId,
        scope: 'codemirror.p14_3.mermaid_qa',
      );
      _mermaidLogSessionId = null;
    }
    _heartbeatWatchdog?.cancel();
    _startupWatchdog?.cancel();
    _lifecycle.dispose();
    _retirePendingSnapshots();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final keyboardVisible = mediaQuery.viewInsets.bottom > 0;
    final selectionLength = (_selectionHead - _selectionAnchor).abs();
    final memorySummary =
        'Host process RSS: ${_memoryValue(_hostRssBytes)}  •  '
        'WebView JS heap: ${_memoryValue(_jsHeapUsedBytes)}'
        '${_jsHeapTotalBytes == null ? '' : ' / ${_memoryValue(_jsHeapTotalBytes)}'}';

    return PopScope<void>(
      canPop: _allowRoutePop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_verifyAndClose());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          title: Text(
            widget.mermaidQa
                ? 'P14.3 — Mermaid Rendering QA'
                : 'CodeMirror 6 — P12 Tables QA',
          ),
          leading: IconButton(
            tooltip: 'Verify and close test screen',
            onPressed: _verifyAndClose,
            icon: const Icon(Icons.close),
          ),
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final editorHeight =
                (constraints.maxHeight * (keyboardVisible ? 0.42 : 0.52))
                    .clamp(280.0, 520.0)
                    .toDouble();
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                8,
                6,
                8,
                mediaQuery.padding.bottom + 24,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_status, textAlign: TextAlign.center),
                    if (widget.mermaidQa)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
                        child: Column(
                          children: [
                            const Text(
                              'تحقق من ظهور المخطط العربي، ثم اضغط عليه لتحرير المصدر. '
                              'للنسخ: اضغط مطولاً على المعاينة واختر Copy.',
                              textAlign: TextAlign.center,
                            ),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _ready && !_stressRunning
                                      ? _inspectMermaidPreview
                                      : null,
                                  icon: const Icon(Icons.verified_outlined),
                                  label: const Text('فحص الرسم وRTL وعزل SVG'),
                                ),
                                FilledButton.icon(
                                  onPressed: _ready && !_recreating
                                      ? () => _recreateWebView(
                                          failMermaidRuntime: true,
                                        )
                                      : null,
                                  icon: const Icon(Icons.warning_amber),
                                  label: const Text('محاكاة فشل Runtime'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _mermaidQaExporting
                                      ? null
                                      : _shareMermaidQaReport,
                                  icon: _mermaidQaExporting
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.ios_share),
                                  label: Text(
                                    _mermaidQaExporting
                                        ? 'جارٍ تجهيز التقرير…'
                                        : 'تصدير تقرير التشخيص والسجلات',
                                  ),
                                ),
                              ],
                            ),
                            if (_stressStatus != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: SelectableText(
                                  _stressStatus!,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
                        child: Column(
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _ready && !_stressRunning
                                    ? _runStressSuite
                                    : null,
                                icon: _stressRunning
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.speed),
                                label: Text(
                                  _stressRunning
                                      ? 'الاختبارات المكثفة قيد التشغيل…'
                                      : 'تشغيل اختبارات قبول الجداول بالكامل',
                                ),
                              ),
                            ),
                            if (_stressStatus != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  _stressStatus!,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            if (_stressReport != null) ...[
                              Text(
                                'النتيجة: ' +
                                    (((_stressReport!['summary']
                                                as Map?)?['passed'] ==
                                            true)
                                        ? 'PASS'
                                        : 'CHECK LOGS') +
                                    ' • معاينة p95: ' +
                                    (((_stressReport!['summary']
                                                as Map?)?['preview_frame_p95_ms'] ??
                                            'N/A')
                                        .toString()) +
                                    ' ms • كشف المصدر p95: ' +
                                    (((_stressReport!['summary']
                                                as Map?)?['source_reveal_frame_p95_ms'] ??
                                            'N/A')
                                        .toString()) +
                                    ' ms',
                                textAlign: TextAlign.center,
                                textDirection: TextDirection.ltr,
                              ),
                              OutlinedButton.icon(
                                onPressed: _shareStressReport,
                                icon: const Icon(Icons.share),
                                label: const Text('تصدير التقرير وملفات Logs'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 2,
                        runSpacing: 0,
                        children: [
                          IconButton(
                            tooltip: 'تحديد المستند بالكامل',
                            onPressed: _ready
                                ? () => _invokeEditorAction('selectAll')
                                : null,
                            icon: const Icon(Icons.select_all),
                          ),
                          IconButton(
                            tooltip: 'إعادة التركيز وإظهار لوحة المفاتيح',
                            onPressed: _ready
                                ? () => _invokeEditorAction('focusEditor')
                                : null,
                            icon: const Icon(Icons.keyboard),
                          ),
                          IconButton(
                            tooltip: 'إخفاء لوحة المفاتيح',
                            onPressed: _ready
                                ? () => _invokeEditorAction('blurEditor')
                                : null,
                            icon: const Icon(Icons.keyboard_hide),
                          ),
                          IconButton(
                            tooltip: 'تصغير خط المحرر',
                            onPressed: _ready
                                ? () => _changeFontSize(-2)
                                : null,
                            icon: const Icon(Icons.text_decrease),
                          ),
                          Semantics(
                            label: 'حجم الخط $_fontSize بكسل',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text('A $_fontSize'),
                            ),
                          ),
                          IconButton(
                            tooltip: 'تكبير خط المحرر',
                            onPressed: _ready ? () => _changeFontSize(2) : null,
                            icon: const Icon(Icons.text_increase),
                          ),
                          IconButton(
                            tooltip: 'إعادة إنشاء WebView مع الحفاظ على النص',
                            onPressed:
                                _ready && !_recreating && !_closeInProgress
                                    ? _recreateWebView
                                : null,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      child: Column(
                        children: [
                          Text(
                            'Session #$_sessionGeneration  •  '
                            'Page ready: ${_pageReadyMs ?? '…'} ms  •  '
                            'Editor ready: ${_editorReadyMs ?? '…'} ms',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          Text(
                            memorySummary,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          Text(
                            'Recreated: ${_lifecycle.webViewRecreations}  •  '
                            'Background/Resume: ${_lifecycle.backgroundTransitions}/'
                            '${_lifecycle.resumeTransitions}  •  '
                            'Resume checks: $_resumeSnapshotChecks '
                            '(failed $_resumeSnapshotFailures, recovered $_resumeSnapshotRecoveries)',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          Text(
                            'Resize: ${_lifecycle.viewportChanges}  •  '
                            'Max heartbeat gap: ${_lifecycle.maximumHeartbeatGapMs} ms  •  '
                            'Suspected stalls: ${_lifecycle.suspectedStalls}  •  '
                            'Stale messages dropped: ${_lifecycle.staleMessages}',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          if (_lastWebViewDiagnostic != null ||
                              _lastJavaScriptConsoleError != null)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 140),
                              child: SingleChildScrollView(
                                child: Column(
                                  children: [
                                    if (_lastWebViewDiagnostic != null)
                                      SelectableText(
                                        _lastWebViewDiagnostic!,
                                        textDirection: TextDirection.ltr,
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    if (_lastJavaScriptConsoleError != null)
                                      SelectableText(
                                        'JavaScript console: $_lastJavaScriptConsoleError',
                                        textDirection: TextDirection.ltr,
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (_viewportLabel != null)
                            Text(
                              'Viewport: $_viewportLabel',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          if (_firstEditorReadyMs != null)
                            Text(
                              'First editor ready: $_firstEditorReadyMs ms',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Semantics(
                        liveRegion: true,
                        label:
                            'موضع التحديد من $_selectionAnchor إلى $_selectionHead، '
                            'التركيز ${_editorFocused ? 'داخل المحرر' : 'خارج المحرر'}، '
                            'لوحة المفاتيح ${keyboardVisible ? 'ظاهرة' : 'مخفية'}',
                        child: Text(
                          'Selection: $_selectionAnchor → $_selectionHead '
                          '($selectionLength)  •  '
                          '${_editorFocused ? 'Focus: yes' : 'Focus: no'}  •  '
                          '${keyboardVisible ? 'Keyboard: visible' : 'Keyboard: hidden'}',
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    SizedBox(
                      height: editorHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: WebViewWidget(
                          key: ValueKey<int>(_sessionGeneration),
                          controller: _webView,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        'Dart mirror (read-only): ${_mirror.length} characters; '
                        'revision $_lastSequence',
                        textDirection: TextDirection.rtl,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    if (!_ready) ...[
                      const LinearProgressIndicator(),
                      if (_status.contains('timed out') ||
                          _status.contains('failed to load') ||
                          _status.contains('initialization failed'))
                        TextButton.icon(
                          onPressed: _startWebViewSession,
                          icon: const Icon(Icons.refresh),
                          label: const Text('إعادة محاولة تحميل محرر الاختبار'),
                        ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
