import 'package:flutter/material.dart';
import 'package:observant/features/notes/dev/codemirror6_renderer_lifecycle_qa.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: CodeMirrorRendererLifecycleQaScreen(),
    ),
  );
}
