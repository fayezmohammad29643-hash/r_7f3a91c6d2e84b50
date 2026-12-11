// ============================================================================
// FILE: lib/core/database/supabase_other_storage_service.dart
// Description: تنزيل ملفات البيانات عند الحاجة من Supabase Storage / other
// مع تحقق من الملف، وكتابة مرحلية آمنة، ومنع التنزيل المتزامن المكرر.
// ============================================================================

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseOtherStorageService {
  SupabaseOtherStorageService._();

  static const String bucketName = 'other';
  static const int defaultMinimumFileSize = 10000;

  static final Map<String, Future<File>> _pendingDownloads = {};

  /// Returns a valid local copy, downloading it only when it is missing or
  /// invalid. [validate] must open and verify the downloaded file's structure.
  static Future<File> ensureLocalFile({
    required String storagePath,
    required String localPath,
    required String description,
    required Future<void> Function(String path) validate,
    int minimumFileSize = defaultMinimumFileSize,
  }) async {
    if (storagePath.isEmpty ||
        storagePath.startsWith('/') ||
        storagePath.split('/').any((part) => part == '..')) {
      throw ArgumentError.value(storagePath, 'storagePath', 'مسار تخزين غير آمن.');
    }

    final key = p.absolute(localPath);
    final pending = _pendingDownloads[key];
    if (pending != null) return pending;

    final operation = _ensureLocalFile(
      storagePath: storagePath,
      localPath: key,
      description: description,
      validate: validate,
      minimumFileSize: minimumFileSize,
    );
    _pendingDownloads[key] = operation;

    try {
      return await operation;
    } finally {
      if (identical(_pendingDownloads[key], operation)) {
        _pendingDownloads.remove(key);
      }
    }
  }

  static Future<File> _ensureLocalFile({
    required String storagePath,
    required String localPath,
    required String description,
    required Future<void> Function(String path) validate,
    required int minimumFileSize,
  }) async {
    final destination = File(localPath);
    await destination.parent.create(recursive: true);

    if (await destination.exists()) {
      try {
        if (await destination.length() >= minimumFileSize) {
          await validate(destination.path);
          return destination;
        }
      } catch (error) {
        debugPrint(
          'SupabaseOtherStorageService: local $description is invalid; '
          'a fresh copy will be downloaded: $error',
        );
      }
    }

    final staging = File('${destination.path}.part');
    try {
      if (await staging.exists()) await staging.delete();

      // Supabase is initialized by SupabaseSyncService before runApp().
      final bytes = await Supabase.instance.client.storage
          .from(bucketName)
          .download(storagePath);

      if (bytes.length < minimumFileSize) {
        throw FormatException(
          'الملف الذي وصل من Supabase أصغر من الحجم المتوقع: ${bytes.length} بايت.',
        );
      }

      await staging.writeAsBytes(bytes, flush: true);
      await validate(staging.path);

      // Keep the previous local copy untouched until the new file validates.
      if (await destination.exists()) await destination.delete();
      final installed = await staging.rename(destination.path);
      debugPrint(
        'SupabaseOtherStorageService: downloaded $description '
        'from $bucketName/$storagePath (${bytes.length} bytes).',
      );
      return installed;
    } catch (error, stackTrace) {
      try {
        if (await staging.exists()) await staging.delete();
      } catch (_) {}

      debugPrint(
        'SupabaseOtherStorageService: download failed for '
        '$bucketName/$storagePath: $error\n$stackTrace',
      );
      Error.throwWithStackTrace(
        StateError(
          'تعذر تنزيل $description من التخزين السحابي. '
          'تحقق من اتصال الإنترنت وإتاحة الملف في Supabase Storage.',
        ),
        stackTrace,
      );
    }
  }
}
