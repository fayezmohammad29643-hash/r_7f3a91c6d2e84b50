import 'package:flutter/material.dart';

import 'package:observant/features/notes/dev/codemirror6_webview_spike.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const P12TableQaApp());
}

class P12TableQaApp extends StatelessWidget {
  const P12TableQaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Observant P12 Tables QA',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
    home: const CodeMirror6WebViewSpike(),
  );
}
