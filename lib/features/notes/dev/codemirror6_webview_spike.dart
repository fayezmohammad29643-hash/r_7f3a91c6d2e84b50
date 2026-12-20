import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'codemirror6_bridge_protocol.dart';

/// Developer-only proof screen. It is intentionally not wired into production
/// note navigation and does not read or write the NotesRepository.
class CodeMirror6WebViewSpike extends StatefulWidget {
  const CodeMirror6WebViewSpike({super.key});

  @override
  State<CodeMirror6WebViewSpike> createState() =>
      _CodeMirror6WebViewSpikeState();
}

class _CodeMirror6WebViewSpikeState extends State<CodeMirror6WebViewSpike> {
  static const _initialSource =
      '# اختبار CodeMirror 6\n\n'
      'نص عربي مع English و emoji 🙂\n\n'
      'This English paragraph should start at the left edge.\n\n'
      '- [ ] تحرير المصدر\n'
      'فقرة عربية طويلة لاختبار التحديد والنسخ واللصق وتحريك مقابض التحديد.\n\n'
      'Mixed text: العربية 123 https://example.com';

  late final WebViewController _webView;
  final String _editorId = 'spike-${DateTime.now().microsecondsSinceEpoch}';
  String _mirror = _initialSource;
  String _status = 'Loading local editor assets…';
  int _lastSequence = 0;
  int _selectionAnchor = 0;
  int _selectionHead = 0;
  int _fontSize = 16;
  bool _editorFocused = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _webView = WebViewController();
    unawaited(_configureWebView());
  }

  Future<void> _configureWebView() async {
    await _webView.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _webView.setBackgroundColor(const Color(0x00000000));
    await _webView.addJavaScriptChannel(
      'ObservantBridge',
      onMessageReceived: _onJavaScriptMessage,
    );
    await _webView.loadFlutterAsset('assets/codemirror6_spike/index.html');
  }

  void _onJavaScriptMessage(JavaScriptMessage message) {
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map<String, dynamic> || decoded['protocolVersion'] != 1) {
        throw const FormatException('invalid_protocol_message');
      }

      switch (decoded['type']) {
        case 'ready':
          unawaited(_initializeEditor());
          break;
        case 'initialized':
          if (!mounted) return;
          setState(() {
            _ready = true;
            _status = 'CodeMirror ready; local assets loaded.';
          });
          break;
        case 'selection':
          final selection = CodeMirrorSelectionSnapshot.decode(message.message);
          if (selection.editorId != _editorId) {
            throw const FormatException('selection_editor_mismatch');
          }
          if (!mounted) return;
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
          if (!mounted) return;
          setState(() {
            _mirror = nextSource;
            _lastSequence = batch.sequence;
            _status = 'Bridge synchronized at sequence $_lastSequence.';
          });
          break;
        case 'snapshot':
          if (decoded['editorId'] != _editorId ||
              decoded['sequence'] is! int ||
              decoded['document'] is! String) {
            throw const FormatException('invalid_snapshot');
          }
          if (!mounted) return;
          setState(() {
            _mirror = decoded['document'] as String;
            _lastSequence = decoded['sequence'] as int;
            _status = 'Full snapshot reconciled at sequence $_lastSequence.';
          });
          break;
        case 'error':
          if (!mounted) return;
          setState(() => _status = 'JavaScript error: ${decoded['code']}');
          break;
        default:
          throw const FormatException('unknown_message_type');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = 'Bridge rejected a message: $error');
    }
  }

  Future<void> _initializeEditor() async {
    final payload = jsonEncode({
      'editorId': _editorId,
      'document': _initialSource,
      'revision': 0,
    });
    await _webView.runJavaScript(
      'window.ObservantCodeMirror.initialize($payload);',
    );
  }

  Future<void> _requestSnapshot() async {
    final requestId = 'snapshot-${DateTime.now().microsecondsSinceEpoch}';
    await _webView.runJavaScript(
      'window.ObservantCodeMirror.requestSnapshot(${jsonEncode(requestId)});',
    );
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

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final selectionLength = (_selectionHead - _selectionAnchor).abs();

    return Scaffold(
      appBar: AppBar(title: const Text('CodeMirror 6 — isolated spike')),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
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
          Expanded(flex: 3, child: WebViewWidget(controller: _webView)),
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
    );
  }
}
