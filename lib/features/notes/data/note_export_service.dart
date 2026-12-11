import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/note_page.dart';

/// Exports the canonical Markdown body without projecting legacy block data
/// or injecting page metadata into the document.
class NoteExportService {
  const NoteExportService({this.exportDirectoryProvider});

  final Future<Directory> Function()? exportDirectoryProvider;

  String toMarkdown({required NotePage page}) => page.contentMd;

  Future<File> writeMarkdown({required NotePage page}) async {
    final directory = await (exportDirectoryProvider ??
        getApplicationDocumentsDirectory)();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '${_safeName(page.title)}.md'));
    await file.writeAsString(page.contentMd, encoding: utf8, flush: true);
    return file;
  }

  static String _safeName(String value) {
    final normalized = value.trim().isEmpty ? 'observant-note' : value.trim();
    final safe = normalized
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe.length > 70 ? safe.substring(0, 70) : safe;
  }
}
