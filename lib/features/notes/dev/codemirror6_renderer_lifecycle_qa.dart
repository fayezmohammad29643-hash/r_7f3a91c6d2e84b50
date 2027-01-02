import 'dart:async';

import 'package:flutter/material.dart';

import '../editor/host/note_editor_host.dart';
import '../editor/host/webview_note_editor_host.dart';

/// Standalone Android QA screen used only by the renderer-lifecycle test APK.
/// It never opens NotesRepository or changes production note data.
class CodeMirrorRendererLifecycleQaScreen extends StatefulWidget {
  const CodeMirrorRendererLifecycleQaScreen({super.key});

  @override
  State<CodeMirrorRendererLifecycleQaScreen> createState() =>
      _CodeMirrorRendererLifecycleQaScreenState();
}

class _CodeMirrorRendererLifecycleQaScreenState
    extends State<CodeMirrorRendererLifecycleQaScreen>
    with WidgetsBindingObserver {
  static const _seedDocument =
      '# P03.3 — اختبار استعادة Renderer\n\n'
      'اكتب نصاً عربياً وعدّله قبل اختبار التعطيل.\n\n'
      'English paragraph with a stable marker: RENDERER-RECOVERY-2026.\n\n'
      'Mixed text: Observant العربية 123 🙂\n';

  static const _rendererCrashTestEnabled = bool.fromEnvironment(
    'OBSERVANT_ENABLE_RENDERER_TEST_HOOK',
    defaultValue: false,
  );

  late final WebViewNoteEditorHost _host = WebViewNoteEditorHost();
  StreamSubscription<NoteEditorHostEvent>? _subscription;
  bool _ready = false;
  bool _opening = true;
  int _revision = 0;
  int _recoveries = 0;
  String _status = 'جارٍ تهيئة WebView المحلية…';
  String? _snapshotDocument;
  String? _baselineDocument;
  String? _snapshotStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _host.events.listen(_handleHostEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_open());
    });
  }

  Future<void> _open() async {
    try {
      await _host.initialize();
      await _host.openDocument(
        documentId: 'codemirror-renderer-qa-document',
        sessionId: 'codemirror-renderer-qa-session',
        markdown: _seedDocument,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _ready = false;
        _status = 'تعذر فتح محرر الاختبار: ${error.toString()}';
      });
    }
  }

  void _handleHostEvent(NoteEditorHostEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case NoteEditorHostEventType.surfaceChanged:
        setState(() {});
        break;
      case NoteEditorHostEventType.attachmentRequested:
        // Renderer QA does not exercise page-owned attachment resolution.
        break;
      case NoteEditorHostEventType.ready:
        setState(() {
          _ready = true;
          _opening = false;
          _revision = event.revision ?? _revision;
          _status = _recoveries > 0
              ? 'نجحت إعادة إنشاء WebView واستعادة النص.'
              : 'المحرر جاهز. اكتب تعديلات قبل محاكاة التعطل.';
        });
        break;
      case NoteEditorHostEventType.recovering:
        setState(() {
          _ready = false;
          _opening = true;
          _recoveries++;
          _snapshotStatus = null;
          _status = 'اكتشاف فشل الصفحة؛ جارٍ إنشاء WebView جديدة…';
        });
        break;
      case NoteEditorHostEventType.documentChanged:
        setState(() => _revision = event.revision ?? _revision);
        break;
      case NoteEditorHostEventType.snapshot:
        break;
      case NoteEditorHostEventType.selectionChanged:
        break;
      case NoteEditorHostEventType.error:
        setState(() {
          _ready = false;
          _opening = false;
          _status = 'خطأ المضيف: ${event.errorCode ?? 'unknown'}';
        });
        break;
      case NoteEditorHostEventType.terminated:
        setState(() {
          _ready = false;
          _opening = false;
          _status = 'تم إنهاء جلسة المحرر.';
        });
        break;
    }
  }

  Future<void> _takeSnapshot() async {
    if (!_host.isReady) return;
    setState(() {
      _snapshotStatus = 'جارٍ طلب Snapshot…';
    });
    try {
      final snapshot = await _host.requestSnapshot();
      if (!mounted) return;
      final isRecoveryComparison = _recoveries > 0;
      final matchesBaseline = _baselineDocument == snapshot.document;
      setState(() {
        _revision = snapshot.revision;
        _snapshotDocument = snapshot.document;
        if (!isRecoveryComparison) {
          _baselineDocument = snapshot.document;
          _snapshotStatus =
              'BASELINE CAPTURED — revision ${snapshot.revision}, '
              '${snapshot.document.length} characters. Now simulate Renderer termination.';
        } else {
          _snapshotStatus = matchesBaseline
              ? 'RECOVERY PASS — restored text exactly matches the pre-crash baseline.'
              : 'RECOVERY MISMATCH — the restored text differs from the pre-crash baseline.';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _snapshotStatus = 'Snapshot FAILED — ${error.toString()}');
    }
  }

  Future<void> _simulateRendererTermination() async {
    if (!_ready) return;
    setState(() {
      _status = 'أُرسل طلب إنهاء Renderer إلى Android…';
      _snapshotStatus = null;
    });
    try {
      await _host.simulateRendererTerminationForTesting();
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = 'تعذر محاكاة التعطل: ${error.toString()}');
    }
  }

  Future<void> _retry() async {
    setState(() {
      _opening = true;
      _ready = false;
      _status = 'جارٍ إعادة المحاولة…';
    });
    try {
      await _host.initialize();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _status = 'فشلت إعادة المحاولة: ${error.toString()}';
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Mirror production screen behavior so background/foreground QA also
      // exercises the native WebView health/recreation path.
      unawaited(_host.handleAppResume());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    unawaited(_host.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rendererLabel = _rendererCrashTestEnabled
        ? 'اختبار Renderer الأصلي مفعّل'
        : 'اختبار Renderer الأصلي غير مفعّل في هذه النسخة';

    return Scaffold(
      appBar: AppBar(title: const Text('P03.3 — Android Renderer QA')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Text(
                    _status,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'حالة المحرر: ${_ready
                        ? 'READY'
                        : _opening
                        ? 'RECOVERING'
                        : 'NOT READY'}'
                    '  •  Revision: $_revision  •  Recoveries: $_recoveries',
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                  ),
                  Text(rendererLabel, textAlign: TextAlign.center),
                  if (_rendererCrashTestEnabled && _baselineDocument == null)
                    const Text(
                      'احفظ النص المرجعي أولاً قبل محاكاة Renderer.',
                      textAlign: TextAlign.center,
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      FilledButton.icon(
                        onPressed: _ready ? _takeSnapshot : null,
                        icon: const Icon(Icons.fact_check_outlined),
                        label: Text(
                          _recoveries == 0
                              ? 'حفظ النص المرجعي'
                              : 'مقارنة النص المستعاد',
                        ),
                      ),
                      if (_rendererCrashTestEnabled)
                        FilledButton.tonalIcon(
                          onPressed: _ready && _baselineDocument != null
                              ? _simulateRendererTermination
                              : null,
                          icon: const Icon(Icons.broken_image_outlined),
                          label: const Text('محاكاة انتهاء Renderer'),
                        ),
                      OutlinedButton.icon(
                        onPressed: !_ready && !_opening ? _retry : null,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                  if (_snapshotStatus != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _snapshotStatus!,
                      textAlign: TextAlign.center,
                      textDirection: TextDirection.ltr,
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(flex: 3, child: _host.buildSurface()),
            const Divider(height: 1),
            Expanded(
              flex: 2,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  _snapshotDocument == null
                      ? 'بعد الاستعادة، اضغط «تحقق من Snapshot» لمقارنة النص المستعاد.\n\nهذا تطبيق QA معزول ولا يقرأ أو يكتب NotesRepository أو SQLite.'
                      : 'Snapshot document (read-only):\n\n$_snapshotDocument',
                  textDirection: TextDirection.rtl,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
