import 'package:flutter/material.dart';

import 'package:observant/features/notes/dev/p07_qa_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const P07QaApp());
}

class P07QaApp extends StatelessWidget {
  const P07QaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Observant P07 QA',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
        home: const P07QaHomeScreen(),
      );
}
