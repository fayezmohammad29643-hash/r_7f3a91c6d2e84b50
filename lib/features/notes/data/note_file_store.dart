import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'note_id_generator.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

/// Stores note media in an app-owned directory so temporary picker paths never
/// become part of the user's persistent note data.
class NoteFileStore {
  factory NoteFileStore({
    Future<Directory> Function()? documentsDirectory,
    Future<Directory> Function()? legacyDocumentsDirectory,
  }) {
    return NoteFileStore._(
      documentsDirectory: documentsDirectory,
      legacyDocumentsDirectory: legacyDocumentsDirectory,
    );
  }

  NoteFileStore._({
    Future<Directory> Function()? documentsDirectory,
    this._legacyDocumentsDirectory,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documentsDirectory;
  final Future<Directory> Function()? _legacyDocumentsDirectory;

  static const int maxImageBytes = 20 * 1024 * 1024;
  static const int maxAttachmentBytes = 100 * 1024 * 1024;

  /// Cached application documents directory. It lets widgets (which must build
  /// synchronously) re-resolve a stored media path if the app container moved.
  static String? _knownDocumentsPath;

  /// Call once before media is rendered so [existingPath] can fall back to the
  /// current documents directory when an old absolute path is no longer valid.
  Future<void> warmUp() async {
    try {
      _knownDocumentsPath = (await _documentsDirectory()).path;
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
      // The direct stored path is still used when the lookup is unavailable.
    }
  }

  /// Returns a path that really exists for [storedPath], or null.
  ///
  /// Stored paths are absolute. If the app container changed (reinstall,
  /// restore, OS migration) the same file lives under the new documents
  /// directory, so the `notes/pages/...` suffix is re-based before giving up.
  static String? existingPath(String? storedPath) {
    final value = storedPath?.trim() ?? '';
    if (value.isEmpty) return null;
    try {
      if (File(value).existsSync()) return value;
      final normalized = value.replaceAll('\\', '/');
      final marker = normalized.indexOf('/notes/pages/');
      final documents = _knownDocumentsPath;
      if (marker >= 0 && documents != null) {
        final rebased = p.join(documents, normalized.substring(marker + 1));
        if (File(rebased).existsSync()) return rebased;
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
      // Treat unreadable paths as unavailable.
    }
    return null;
  }

  Future<StoredNoteFile> storePath({
    required String sourcePath,
    required String pageId,
    required String folder,
    required String originalName,
    int maxBytes = maxImageBytes,
  }) async {
    _validateDestination(pageId, folder);
    _validateFileType(originalName, folder);
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw StateError('الملف الأصلي غير متاح.');
    }
    final size = await source.length();
    _validateSize(size, maxBytes);

    final destination = await _createDestination(
      pageId: pageId,
      folder: folder,
      originalName: originalName,
    );
    final pending = File('${destination.path}.pending');
    try {
      await source.copy(pending.path);
      final storedSize = await pending.length();
      _validateSize(storedSize, maxBytes);
      if (storedSize != size) {
        throw StateError('لم تكتمل قراءة الملف الأصلي.');
      }
      await pending.rename(destination.path);
      NoteLogService.instance.log(
        level: 'info',
        scope: 'notes.file_store',
        event: 'media_file_stored',
        message: 'A note media file was copied into managed storage.',
        metadata: {'folder': folder, 'size_bytes': storedSize},
      );
      return StoredNoteFile(
        path: destination.path,
        sizeBytes: storedSize,
        mimeType: mimeTypeForName(originalName),
        checksum: await _sha256File(destination),
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
      await pending.delete().catchError((_) => pending);
      await destination.delete().catchError((_) => destination);
      rethrow;
    }
  }

  Future<StoredNoteFile> storePlatformFile({
    required PlatformFile pickedFile,
    required String pageId,
    required String folder,
    int maxBytes = maxAttachmentBytes,
  }) async {
    _validateDestination(pageId, folder);
    _validateFileType(pickedFile.name, folder);
    // Some providers report size 0 until the stream is read; the real size is
    // validated after the copy below.
    if (pickedFile.size > maxBytes) _validateSize(pickedFile.size, maxBytes);
    final destination = await _createDestination(
      pageId: pageId,
      folder: folder,
      originalName: pickedFile.name,
    );
    final pending = File('${destination.path}.pending');

    try {
      var copiedFromPath = false;
      final sourcePath = pickedFile.path;
      if (sourcePath != null && sourcePath.isNotEmpty) {
        final source = File(sourcePath);
        if (await source.exists()) {
          try {
            await source.copy(pending.path);
            copiedFromPath = true;
          } on FileSystemException {
            NoteLogService.instance.log(
              level: 'info',
              scope: 'notes.data.note_file_store',
              event: 'picker_path_unavailable',
              message: 'The selected file path was unavailable; the byte-stream fallback will be used.',
              stackTrace: StackTrace.current,
            );
            // Some platform providers expose a path that becomes unreadable
            // after the picker closes. Fall back to the stream/bytes below.
            await pending.delete().catchError((_) => pending);
          }
        }
      }

      if (!copiedFromPath && pickedFile.readStream != null) {
        var streamedBytes = 0;
        final sink = pending.openWrite();
        try {
          await for (final chunk in pickedFile.readStream!) {
            if (chunk.isEmpty) continue;
            sink.add(chunk);
            streamedBytes += chunk.length;
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        if (streamedBytes == 0 &&
            pickedFile.bytes != null &&
            pickedFile.bytes!.isNotEmpty) {
          await pending.writeAsBytes(pickedFile.bytes!, flush: true);
        } else if (streamedBytes == 0) {
          throw StateError('تعذر قراءة الملف الذي اخترته.');
        }
      } else if (!copiedFromPath &&
          pickedFile.bytes != null &&
          pickedFile.bytes!.isNotEmpty) {
        await pending.writeAsBytes(pickedFile.bytes!, flush: true);
      } else if (!copiedFromPath) {
        throw StateError('تعذر قراءة الملف الذي اخترته.');
      }

      final storedSize = await pending.length();
      _validateSize(storedSize, maxBytes);
      if (pickedFile.size > 0 && storedSize != pickedFile.size) {
        throw StateError('حجم الملف المقروء لا يطابق الحجم الأصلي.');
      }
      await pending.rename(destination.path);
      NoteLogService.instance.log(
        level: 'info',
        scope: 'notes.file_store',
        event: 'media_file_stored',
        message: 'A selected note attachment was copied into managed storage.',
        metadata: {'folder': folder, 'size_bytes': storedSize},
      );
      return StoredNoteFile(
        path: destination.path,
        sizeBytes: storedSize,
        mimeType: mimeTypeForName(pickedFile.name),
        checksum: await _sha256File(destination),
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
      await pending.delete().catchError((_) => pending);
      await destination.delete().catchError((_) => destination);
      rethrow;
    }
  }

  Future<File> _createDestination({
    required String pageId,
    required String folder,
    required String originalName,
  }) async {
    final documents = await _documentsDirectory();
    final directory = Directory(
      p.join(documents.path, 'notes', 'pages', pageId, folder),
    );
    await directory.create(recursive: true);

    final extension = _safeExtension(originalName);
    return File(
      p.join(directory.path, '${NoteIdGenerator.create('asset')}$extension'),
    );
  }

  /// Deletes only files inside Observant's managed note-media root.
  ///
  /// When [pageId] is supplied the file must also remain inside that page's
  /// private directory. Missing files count as successfully cleaned; paths
  /// outside the managed root and symlink targets are rejected.
  Future<bool> deleteManagedFile(String? filePath, {String? pageId}) async {
    if (filePath == null || filePath.trim().isEmpty) return true;
    try {
      if (pageId != null && !isManagedPathForPage(filePath, pageId)) {
        return false;
      }
      final roots = <Directory>[await _documentsDirectory()];
      final legacyProvider = _legacyDocumentsDirectory;
      if (legacyProvider != null) {
        try {
          final legacy = await legacyProvider();
          if (p.normalize(p.absolute(legacy.path)) !=
              p.normalize(p.absolute(roots.first.path))) {
            roots.add(legacy);
          }
        } catch (error, stackTrace) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.data.note_file_store',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }

      final candidate = p.normalize(p.absolute(filePath));
      for (final documents in roots) {
        final notesRoot = p.normalize(
          p.absolute(p.join(documents.path, 'notes')),
        );
        final managedRoot = p.normalize(p.join(notesRoot, 'pages'));
        final expectedRoot = pageId == null
            ? managedRoot
            : p.normalize(p.join(managedRoot, pageId));
        if (!p.isWithin(expectedRoot, candidate)) continue;
        if (await _containsSymlink(notesRoot, candidate)) return false;
        final type = await FileSystemEntity.type(candidate, followLinks: false);
        if (type == FileSystemEntityType.notFound) return true;
        if (type != FileSystemEntityType.file) return false;
        await File(candidate).delete();
        return true;
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return false;
  }

  /// Checks syntactic ownership without opening or following the target.
  static bool isManagedPathForPage(String? rawPath, String pageId) {
    final value = rawPath?.trim() ?? '';
    if (value.isEmpty) return false;
    try {
      _validateDestination(pageId, 'images');
      final normalized = p.normalize(p.absolute(value));
      final segments = p.split(normalized);
      for (var index = 0; index + 4 < segments.length; index++) {
        if (segments[index] == 'notes' &&
            segments[index + 1] == 'pages' &&
            segments[index + 2] == pageId &&
            const {
              'covers',
              'images',
              'attachments',
            }.contains(segments[index + 3]) &&
            segments[index + 4].isNotEmpty) {
          return true;
        }
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  /// Resolves an existing page-owned file, rebasing an old documents root when
  /// the application container has moved. The returned path has been checked
  /// for symlinks and cannot escape the owning page directory.
  Future<String?> resolveExistingManagedFile(
    String? storedPath, {
    required String pageId,
  }) async {
    if (!isManagedPathForPage(storedPath, pageId)) return null;
    try {
      final currentDocuments = await _documentsDirectory();
      _knownDocumentsPath = currentDocuments.path;
      final roots = <Directory>[currentDocuments];
      final legacyProvider = _legacyDocumentsDirectory;
      if (legacyProvider != null) {
        try {
          final legacy = await legacyProvider();
          if (!roots.any(
            (root) =>
                p.normalize(p.absolute(root.path)) ==
                p.normalize(p.absolute(legacy.path)),
          )) {
            roots.add(legacy);
          }
        } catch (error, stackTrace) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.data.note_file_store',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }

      final segments = p.split(p.normalize(p.absolute(storedPath!)));
      var relativeSegments = <String>[];
      for (var index = 0; index + 3 < segments.length; index++) {
        if (segments[index] == 'notes' &&
            segments[index + 1] == 'pages' &&
            segments[index + 2] == pageId) {
          relativeSegments = segments.skip(index + 3).toList();
          break;
        }
      }
      if (relativeSegments.isEmpty) return null;

      for (final documents in roots) {
        final notesRoot = p.normalize(
          p.absolute(p.join(documents.path, 'notes')),
        );
        final pageRoot = p.normalize(p.join(notesRoot, 'pages', pageId));
        final candidate = p.normalize(
          p.joinAll([pageRoot, ...relativeSegments]),
        );
        if (!p.isWithin(pageRoot, candidate) ||
            await _containsSymlink(notesRoot, candidate)) {
          continue;
        }
        final type = await FileSystemEntity.type(candidate, followLinks: false);
        if (type == FileSystemEntityType.file) return candidate;
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_file_store',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return null;
  }

  /// Lists only regular files in this page's managed media folders. Symlinks,
  /// temporary copies and paths outside the page root are omitted.
  Future<List<ManagedNoteFile>> listManagedFilesForPage(String pageId) async {
    _validateDestination(pageId, 'images');
    final documents = await _documentsDirectory();
    final notesRoot = p.normalize(p.absolute(p.join(documents.path, 'notes')));
    final pageRoot = Directory(p.join(notesRoot, 'pages', pageId));
    if (!await pageRoot.exists()) return const [];
    final rootPath = p.normalize(p.absolute(pageRoot.path));
    if (await FileSystemEntity.type(notesRoot, followLinks: false) ==
        FileSystemEntityType.link) {
      return const [];
    }

    final result = <ManagedNoteFile>[];
    await for (final entity in pageRoot.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final candidate = p.normalize(p.absolute(entity.path));
      if (!p.isWithin(rootPath, candidate) ||
          p.basename(candidate).endsWith('.pending') ||
          await _containsSymlink(notesRoot, candidate)) {
        continue;
      }
      try {
        result.add(
          ManagedNoteFile(
            path: candidate,
            lastModified: await entity.lastModified(),
          ),
        );
      } on FileSystemException {
        // A file that disappears while scanning is handled by the next pass.
      }
    }
    return result;
  }

  static Future<bool> _containsSymlink(
    String managedRoot,
    String candidate,
  ) async {
    var current = managedRoot;
    if (await FileSystemEntity.type(current, followLinks: false) ==
        FileSystemEntityType.link) {
      return true;
    }

    final relative = p.relative(candidate, from: managedRoot);
    for (final segment in p.split(relative)) {
      current = p.join(current, segment);
      if (await FileSystemEntity.type(current, followLinks: false) ==
          FileSystemEntityType.link) {
        return true;
      }
    }
    return false;
  }

  static void _validateDestination(String pageId, String folder) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(pageId)) {
      throw ArgumentError.value(pageId, 'pageId', 'معرّف الصفحة غير صالح.');
    }
    if (!const {'covers', 'images', 'attachments'}.contains(folder)) {
      throw ArgumentError.value(folder, 'folder', 'مجلد المرفقات غير صالح.');
    }
  }

  static void _validateFileType(String fileName, String folder) {
    if (folder != 'images' && folder != 'covers') return;
    final mimeType = mimeTypeForName(fileName);
    if (mimeType == null || !mimeType.startsWith('image/')) {
      throw StateError('نوع الملف لا يتوافق مع مساحة تخزين الصور.');
    }
  }

  static void _validateSize(int size, int maximum) {
    if (size <= 0) throw StateError('الملف فارغ أو غير صالح.');
    if (size > maximum) {
      throw StateError(
        'حجم الملف أكبر من الحد المسموح (${formatBytes(maximum)}).',
      );
    }
  }

  static String _safeExtension(String fileName) {
    final extension = p.extension(fileName).toLowerCase();
    return RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(extension)
        ? extension
        : '.bin';
  }

  /// Resolves a useful MIME type from provider metadata or the file name.
  /// Android document providers often report application/octet-stream even
  /// when the selected file has a well-known image/document extension.
  static String? resolveMimeType({String? mimeType, required String fileName}) {
    final normalized = mimeType?.trim();
    final inferred = mimeTypeForName(fileName);
    if (normalized == null ||
        normalized.isEmpty ||
        normalized.toLowerCase() == 'application/octet-stream') {
      return inferred ??
          (normalized == null || normalized.isEmpty ? null : normalized);
    }
    return normalized;
  }

  static String? mimeTypeForName(String fileName) {
    final extension = p.extension(fileName).toLowerCase();
    return switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      '.heic' => 'image/heic',
      '.avif' => 'image/avif',
      '.bmp' => 'image/bmp',
      '.svg' => 'image/svg+xml',
      '.tif' || '.tiff' => 'image/tiff',
      '.pdf' => 'application/pdf',
      '.txt' => 'text/plain',
      '.md' || '.markdown' => 'text/markdown',
      '.csv' => 'text/csv',
      '.json' => 'application/json',
      '.xml' => 'application/xml',
      '.rtf' => 'application/rtf',
      '.doc' => 'application/msword',
      '.docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      '.odt' => 'application/vnd.oasis.opendocument.text',
      '.xls' => 'application/vnd.ms-excel',
      '.xlsx' =>
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      '.ods' => 'application/vnd.oasis.opendocument.spreadsheet',
      '.ppt' => 'application/vnd.ms-powerpoint',
      '.pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      '.odp' => 'application/vnd.oasis.opendocument.presentation',
      '.zip' => 'application/zip',
      '.rar' => 'application/vnd.rar',
      '.7z' => 'application/x-7z-compressed',
      '.tar' => 'application/x-tar',
      '.gz' => 'application/gzip',
      '.mp3' => 'audio/mpeg',
      '.m4a' => 'audio/mp4',
      '.wav' => 'audio/wav',
      '.aac' => 'audio/aac',
      '.ogg' => 'audio/ogg',
      '.flac' => 'audio/flac',
      '.mp4' || '.m4v' => 'video/mp4',
      '.mov' => 'video/quicktime',
      '.webm' => 'video/webm',
      '.avi' => 'video/x-msvideo',
      '.mkv' => 'video/x-matroska',
      _ => null,
    };
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class ManagedNoteFile {
  const ManagedNoteFile({required this.path, required this.lastModified});

  final String path;
  final DateTime lastModified;
}

class StoredNoteFile {
  const StoredNoteFile({
    required this.path,
    required this.sizeBytes,
    required this.mimeType,
    this.checksum = '',
  });

  final String path;
  final int sizeBytes;
  final String? mimeType;
  final String checksum;
}

Future<String> _sha256File(File file) async =>
    sha256.convert(await file.readAsBytes()).toString();
