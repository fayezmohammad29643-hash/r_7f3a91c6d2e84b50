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
      '- [ ] تحرير المصدر\n';

  late final WebViewController _webView;
  final String _editorId =
      'spike-${DateTime.now().microsecondsSinceEpoch}';
  String _mirror = _initialSource;
  String _status = 'Loading local editor assets…';
  int _lastSequence = 0;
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
      if (decoded is! Map<String, dynamic> ||
          decoded['protocolVersion'] != 1) {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('CodeMirror 6 — isolated spike')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_status),
          ),
          Expanded(
            flex: 3,
            child: WebViewWidget(controller: _webView),
          ),
          const Divider(height: 1),
          Expanded(
            flex: 2,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                'Dart mirror (read-only)\n\n$_mirror',
                textDirection: TextDirection.ltr,
              ),
            ),
          ),
          if (!_ready) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}
