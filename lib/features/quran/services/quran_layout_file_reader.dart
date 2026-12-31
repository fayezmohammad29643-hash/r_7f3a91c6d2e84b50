import 'dart:io';

/// Reads an optional cached layout without a separate filesystem stat.
///
/// A missing or unreadable cache entry is treated as a cache miss so the
/// caller can fall back to the authoritative remote package.
class QuranLayoutFileReader {
  const QuranLayoutFileReader._();

  static Future<String?> readIfPresent(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }
}
