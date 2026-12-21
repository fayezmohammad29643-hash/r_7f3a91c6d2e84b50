import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'note_editor_host_security.dart';

/// Small adapter around the platform WebView so the host lifecycle can be
/// exercised without creating a real PlatformView in unit tests.
abstract interface class NoteEditorWebViewDriver {
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required ValueChanged<String> onMessage,
  });

  Future<void> loadEditorAsset();

  Future<void> runJavaScript(String source);

  Future<Object?> runJavaScriptReturningResult(String source);

  Widget buildSurface();
}

typedef NoteEditorWebViewDriverFactory = NoteEditorWebViewDriver Function({
  required Key surfaceKey,
});

class FlutterNoteEditorWebViewDriver implements NoteEditorWebViewDriver {
  FlutterNoteEditorWebViewDriver({required Key surfaceKey})
    : _surfaceKey = surfaceKey,
      _controller = WebViewController();

  final Key _surfaceKey;
  final WebViewController _controller;

  @override
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required ValueChanged<String> onMessage,
  }) async {
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _controller.setBackgroundColor(const Color(0x00000000));
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            NoteEditorHostSecurity.allowsNavigation(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageStarted: (_) => onPageStarted(),
        onWebResourceError: (error) {
          // Resource failures from subframes must not tear down the editor.
          if (error.isForMainFrame == true) {
            onMainFrameError(error.errorCode, error.description);
          }
        },
      ),
    );
    await _controller.addJavaScriptChannel(
      'ObservantBridge',
      onMessageReceived: (message) => onMessage(message.message),
    );
  }

  @override
  Future<void> loadEditorAsset() => _controller.loadFlutterAsset(
    'assets/notes_editor/codemirror6/index.html',
  );

  @override
  Future<void> runJavaScript(String source) =>
      _controller.runJavaScript(source);

  @override
  Future<Object?> runJavaScriptReturningResult(String source) =>
      _controller.runJavaScriptReturningResult(source);

  @override
  Widget buildSurface() =>
      WebViewWidget(key: _surfaceKey, controller: _controller);
}
