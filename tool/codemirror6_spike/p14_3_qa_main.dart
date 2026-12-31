import 'package:flutter/material.dart';

import 'package:observant/features/notes/dev/codemirror6_webview_spike.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Standalone QA entrypoint: no NotesRepository, account, or SQLite bootstrap.
  await NoteLogService.instance.initialize();
  runApp(const P143MermaidQaApp());
}

class P143MermaidQaApp extends StatelessWidget {
  const P143MermaidQaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Observant P14.3 Mermaid QA',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
    home: const CodeMirror6WebViewSpike(mermaidQa: true),
  );
}
