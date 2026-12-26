import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'note_editor_host_security.dart';

/// Small adapter around the platform WebView so the host lifecycle can be
/// exercised without creating a real PlatformView in unit tests.
abstract interface class NoteEditorWebViewDriver {
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required VoidCallback onRendererGone,
    required ValueChanged<String> onMessage,
  });

  Future<void> loadEditorAsset();
  Future<void> runJavaScript(String source);
  Future<Object?> runJavaScriptReturningResult(String source);

  /// Gives the native WebView surface input focus before focusing its DOM editor.
  Future<void> requestNativeFocus();

  /// Requests the platform soft keyboard after the DOM editor is focused.
  Future<void> showKeyboard();

  /// Hides the platform soft keyboard without replacing the editor document.
  Future<void> hideKeyboard();

  Future<void> dispose();
  Widget buildSurface();
}

abstract interface class NoteEditorRendererTestHooks {
  /// Available only in the isolated, debuggable renderer QA application.
  Future<void> simulateRendererTerminationForTesting();
}

typedef NoteEditorWebViewDriverFactory = NoteEditorWebViewDriver Function({
  required Key surfaceKey,
});

NoteEditorWebViewDriver createDefaultNoteEditorWebViewDriver({
  required Key surfaceKey,
}) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return AndroidNoteEditorWebViewDriver(surfaceKey: surfaceKey);
  }
  return FlutterNoteEditorWebViewDriver(surfaceKey: surfaceKey);
}

/// Uses the maintained Flutter WebView plugin on platforms without the
/// Observant Android renderer callback adapter.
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
    required VoidCallback onRendererGone,
    required ValueChanged<String> onMessage,
  }) async {
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _controller.setBackgroundColor(const Color(0x00000000));
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            request.isMainFrame &&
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

  // The maintained Flutter WebView plugin delegates DOM focus and IME
  // presentation to the platform. Explicit native hooks are needed by the
  // Android-owned PlatformView implementation below.
  @override
  Future<void> requestNativeFocus() async {}

  @override
  Future<void> showKeyboard() async {}

  @override
  Future<void> hideKeyboard() async {}

  @override
  Future<void> dispose() async {}

  @override
  Widget buildSurface() =>
      WebViewWidget(key: _surfaceKey, controller: _controller);
}

/// Android implementation backed by an Observant-owned PlatformView.
///
/// The native WebViewClient owns Android's onRenderProcessGone callback. This
/// is intentionally separate from onWebResourceError, which is not a reliable
/// renderer-termination signal.
class AndroidNoteEditorWebViewDriver
    implements NoteEditorWebViewDriver, NoteEditorRendererTestHooks {
  AndroidNoteEditorWebViewDriver({required Key surfaceKey})
    : _surfaceKey = surfaceKey;

  static const _viewType = 'observant/notes-editor-webview';
  static const _channelPrefix = 'observant/note_editor_webview_';

  final Key _surfaceKey;
  final Completer<MethodChannel> _created = Completer<MethodChannel>();

  MethodChannel? _channel;
  VoidCallback? _onPageStarted;
  void Function(int errorCode, String description)? _onMainFrameError;
  VoidCallback? _onRendererGone;
  ValueChanged<String>? _onMessage;
  bool _disposed = false;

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

  void _onPlatformViewCreated(int viewId) {
    if (_disposed || _created.isCompleted) return;
    final channel = MethodChannel('$_channelPrefix$viewId');
    _channel = channel;
    channel.setMethodCallHandler(_handleNativeCall);
    _created.complete(channel);
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onPageStarted':
        _onPageStarted?.call();
        return null;
      case 'onMainFrameError':
        final arguments = call.arguments;
        if (arguments is Map) {
          final code = arguments['errorCode'];
          final description = arguments['description'];
          if (code is int && description is String) {
            _onMainFrameError?.call(code, description);
          }
        }
        return null;
      case 'onRendererGone':
        _onRendererGone?.call();
        return null;
      case 'onMessage':
        final message = call.arguments;
        if (message is String) _onMessage?.call(message);
        return null;
      default:
        throw MissingPluginException('Unknown Observant WebView callback.');
    }
  }

  Future<MethodChannel> _requireChannel() async {
    if (_disposed) throw StateError('webview_driver_disposed');
    return _created.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () =>
          throw StateError('android_webview_platform_view_timeout'),
    );
  }

  @override
  Future<void> loadEditorAsset() async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('loadEditorAsset');
  }

  @override
  Future<void> runJavaScript(String source) async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('runJavaScript', {'source': source});
  }

  @override
  Future<Object?> runJavaScriptReturningResult(String source) async {
    final channel = await _requireChannel();
    return channel.invokeMethod<Object?>('runJavaScriptReturningResult', {
      'source': source,
    });
  }

  @override
  Future<void> requestNativeFocus() async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('requestNativeFocus');
  }

  @override
  Future<void> showKeyboard() async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('showKeyboard');
  }

  @override
  Future<void> hideKeyboard() async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('hideKeyboard');
  }

  @override
  Future<void> simulateRendererTerminationForTesting() async {
    final channel = await _requireChannel();
    await channel.invokeMethod<void>('simulateRendererTermination');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel?.setMethodCallHandler(null);
    _onPageStarted = null;
    _onMainFrameError = null;
    _onRendererGone = null;
    _onMessage = null;
  }

  @override
  Widget buildSurface() => AndroidView(
    key: _surfaceKey,
    viewType: _viewType,
    layoutDirection: TextDirection.ltr,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: _onPlatformViewCreated,
  );
}
