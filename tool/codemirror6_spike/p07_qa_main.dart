import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_ffi/sqflite_ffi.dart' as sqflite_ffi;

import 'package:observant/features/notes/dev/p07_qa_screen.dart';

Future<void> _configureIsolatedQaDatabase() async {
  if (!Platform.isAndroid) return;
  final support = await getApplicationSupportDirectory();
  final databasePath = path.join(path.dirname(support.path), 'databases');
  final factory = sqflite_ffi.sqfliteDatabaseFactoryFfi;
  await factory.setDatabasesPath(databasePath);
  sqflite.databaseFactory = factory;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _configureIsolatedQaDatabase();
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
