import 'dart:async';
import 'dart:convert';
import 'dart:io' show ProcessInfo;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'codemirror6_bridge_protocol.dart';
import 'codemirror6_lifecycle_diagnostics.dart';

/// Developer-only proof screen. It is intentionally not wired into production
/// note navigation and does not read or write the NotesRepository.
class CodeMirror6WebViewSpike extends StatefulWidget {
  const CodeMirror6WebViewSpike({super.key});

  @override
  State<CodeMirror6WebViewSpike> createState() =>
      _CodeMirror6WebViewSpikeState();
}

class _CodeMirror6WebViewSpikeState extends State<CodeMirror6WebViewSpike>
    with WidgetsBindingObserver {
  static const _initialSource =
      '# اختبار CodeMirror 6\n\n'
      'نص عربي مع English و emoji 🙂\n\n'
      'This English paragraph should start at the left edge.\n\n'
      '- [ ] تحرير المصدر\n'
      'فقرة عربية طويلة لاختبار التحديد والنسخ واللصق وتحريك مقابض التحديد.\n\n'
      'Mixed text: العربية 123 https://example.com';

  static const _heartbeatTimeout = Duration(seconds: 4);

  final CodeMirrorLifecycleDiagnostics _lifecycle =
      CodeMirrorLifecycleDiagnostics();
  final Map<String, Completer<Map<String, dynamic>>> _pendingSnapshots = {};
  final Map<int, Stopwatch> _sessionStopwatches = {};

  late WebViewController _webView;
  late String _editorId;
  Timer? _heartbeatWatchdog;

  String _mirror = _initialSource;
  String _status = 'Loading local editor assets…';
  String? _viewportLabel;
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

  int get _sessionGeneration => _lifecycle.sessionGeneration;

  bool _isCurrentSession(int generation) =>
      _lifecycle.isCurrentSession(generation);

  int _elapsedForSession(int generation) =>
      _sessionStopwatches[generation]?.elapsedMilliseconds ?? 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) didChangeMetrics();
    });
    unawaited(_startWebViewSession());
    _heartbeatWatchdog = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkHeartbeat(),
    );
  }

  Future<void> _startWebViewSession() async {
    final generation = _lifecycle.beginSession();
    final controller = WebViewController();
    final editorId =
        'spike-${DateTime.now().microsecondsSinceEpoch}-$generation';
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

      await controller.loadFlutterAsset(
        'assets/notes_editor/codemirror6/index.html',
      );
      if (!_isCurrentSession(generation) || !mounted) return;
      setState(() {
        _status = 'Local WebView page loaded; waiting for CodeMirror…';
      });
    } catch (error) {
      if (!_isCurrentSession(generation) || !mounted) return;
      setState(() {
        _status = 'WebView session #$generation failed to load: $error';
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
          final jsHeapUsed = decoded['jsHeapUsedBytes'];
          final jsHeapTotal = decoded['jsHeapTotalBytes'];
          final editorReadyMs = _elapsedForSession(generation);
          int? hostRssBytes;
          try {
            hostRssBytes = ProcessInfo.currentRss;
          } catch (_) {
            // Keep the host memory field unavailable on unsupported runtimes.
          }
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
          setState(() => _status = 'JavaScript error: ${decoded['code']}');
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
      'document': _mirror,
      'revision': _lastSequence,
    });
    try {
      await controller.runJavaScript(
        'window.ObservantCodeMirror.initialize($payload);',
      );
    } catch (error) {
      if (!_isCurrentSession(generation) || !mounted) return;
      setState(() => _status = 'CodeMirror initialization failed: $error');
    }
  }

  Future<Map<String, dynamic>?> _requestSnapshot({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!_ready) return null;

    final generation = _sessionGeneration;
    final requestId = 'snapshot-${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingSnapshots[requestId] = completer;

    try {
      await _webView.runJavaScript(
        'window.ObservantCodeMirror.requestSnapshot(${jsonEncode(requestId)});',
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

  Future<void> _recreateWebView() async {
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

    await _startWebViewSession();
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

  Future<void> _verifyAndClose() async {
    if (_closeInProgress || _allowRoutePop) return;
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
        _status = 'Returned to the editor after the final snapshot check.';
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeatWatchdog?.cancel();
    _lifecycle.dispose();
    _retirePendingSnapshots();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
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
        appBar: AppBar(
          title: const Text('CodeMirror 6 — isolated spike'),
          leading: IconButton(
            tooltip: 'Verify and close test screen',
            onPressed: _verifyAndClose,
            icon: const Icon(Icons.close),
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
              child: Text(_status, textAlign: TextAlign.center),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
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
                    onPressed: _ready ? () => _changeFontSize(-2) : null,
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
                    onPressed: _ready && !_recreating && !_closeInProgress
                        ? _recreateWebView
                        : null,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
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
            Expanded(
              flex: 3,
              child: WebViewWidget(
                key: ValueKey<int>(_sessionGeneration),
                controller: _webView,
              ),
            ),
            const Divider(height: 1),
            Expanded(
              flex: 2,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  'Dart mirror (read-only)\n\n$_mirror',
                  textDirection: TextDirection.rtl,
                ),
              ),
            ),
            if (!_ready) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
