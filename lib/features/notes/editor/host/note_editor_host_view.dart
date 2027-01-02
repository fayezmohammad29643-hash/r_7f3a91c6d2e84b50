import 'dart:async';

import 'package:flutter/widgets.dart';

import 'note_editor_host.dart';

class NoteEditorHostView extends StatefulWidget {
  const NoteEditorHostView({required this.host, super.key, this.onEvent});

  final NoteEditorHost host;
  final ValueChanged<NoteEditorHostEvent>? onEvent;

  @override
  State<NoteEditorHostView> createState() => _NoteEditorHostViewState();
}

class _NoteEditorHostViewState extends State<NoteEditorHostView> {
  StreamSubscription<NoteEditorHostEvent>? _subscription;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant NoteEditorHostView old) {
    super.didUpdateWidget(old);
    if (old.host != widget.host) _attach();
  }

  void _attach() {
    final host = widget.host;
    _failed = false;
    unawaited(_subscription?.cancel());
    _subscription = host.events.listen((event) => widget.onEvent?.call(event));
    unawaited(
      host.initialize().catchError((Object _) {
        // A late error from a replaced host must not poison the new surface.
        if (mounted && identical(widget.host, host)) {
          setState(() => _failed = true);
        }
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed
      ? const Center(child: Text('تعذر تشغيل محرر الملاحظات.'))
      : widget.host.buildSurface();
}
