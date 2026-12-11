import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';

import '../models/note_attachment.dart';
import '../models/note_page.dart';
import 'note_file_store.dart';
import 'note_id_generator.dart';
import 'notes_repository.dart';

class NoteImportResult {
  const NoteImportResult({required this.page, this.warnings = const []});
  final NotePage page;
  final List<String> warnings;
}

class NoteTransferService {
  NoteTransferService({
    required NotesRepository repository,
    required NoteFileStore fileStore,
    Future<Directory> Function()? exportDirectoryProvider,
  }) : _repository = repository,
       _fileStore = fileStore,
       _exportDirectoryProvider = exportDirectoryProvider;

  static const int maxMarkdownBytes = 20 * 1024 * 1024;
  static const int maxBundleBytes = 120 * 1024 * 1024;
  static const int maxBundleExpandedBytes = 250 * 1024 * 1024;
  static const int maxBundleEntries = 1002;

  final NotesRepository _repository;
  final NoteFileStore _fileStore;
  final Future<Directory> Function()? _exportDirectoryProvider;

  static const NoteMarkdownEngine _markdownEngine = NoteMarkdownEngine();

  static List<NoteMarkdownReference> _attachmentReferences(String markdown) =>
      _markdownEngine
          .parse(markdown)
          .references
          .where(
            (reference) =>
                reference.type == NoteMarkdownReferenceType.attachment,
          )
          .toList(growable: false);

  static Set<String> _attachmentIds(String markdown) =>
      _attachmentReferences(markdown)
          .map((reference) => reference.targetId)
          .where((id) => id.isNotEmpty)
          .toSet();

  Future<File> exportMarkdown(NotePage page) async {
    final directory = await _exportDirectory();
    final file = File(p.join(directory.path, _safeName(page.title) + '.md'));
    await file.writeAsString(page.contentMd, encoding: utf8, flush: true);
    return file;
  }

  Future<File> exportBundle({
    required NotePage page,
    required List<NoteAttachment> attachments,
  }) async {
    final contentBytes = utf8.encode(page.contentMd);
    if (contentBytes.length > maxMarkdownBytes)
      throw StateError('محتوى الملاحظة يتجاوز حد التصدير.');
    final ids = _attachmentIds(page.contentMd);
    final byId = <String, NoteAttachment>{};
    for (final attachment in attachments) {
      if (byId.containsKey(attachment.id)) throw StateError('تكرر معرّف مرفق.');
      byId[attachment.id] = attachment;
    }
    final archive = Archive()
      ..addFile(ArchiveFile('content.md', contentBytes.length, contentBytes));
    final manifestAttachments = <Map<String, Object?>>[];
    Map<String, Object?>? coverManifest;
    var expandedSize = contentBytes.length;
    final rawCoverPath = page.coverLocalPath?.trim();
    if (rawCoverPath != null && rawCoverPath.isNotEmpty) {
      final coverPath = await _fileStore.resolveExistingManagedFile(
        rawCoverPath,
        pageId: page.id,
      );
      if (coverPath == null) {
        throw StateError('ملف غلاف الملاحظة مفقود أو غير آمن.');
      }
      final coverName = 'cover' + p.extension(coverPath).toLowerCase();
      final coverMime = NoteFileStore.mimeTypeForName(coverName);
      if (coverMime == null || !coverMime.startsWith('image/')) {
        throw StateError('صيغة غلاف الملاحظة غير مدعومة للتصدير.');
      }
      final coverFile = File(coverPath);
      final coverLength = await coverFile.length();
      if (coverLength <= 0 || coverLength > NoteFileStore.maxImageBytes) {
        throw StateError('حجم غلاف الملاحظة غير صالح للتصدير.');
      }
      final coverBytes = await coverFile.readAsBytes();
      if (coverBytes.length != coverLength) {
        throw StateError('لم تكتمل قراءة غلاف الملاحظة.');
      }
      expandedSize += coverBytes.length;
      if (expandedSize > maxBundleExpandedBytes) {
        throw StateError('حجم الحزمة يتجاوز الحد المسموح.');
      }
      final coverChecksum = sha256.convert(coverBytes).toString();
      final archivePath = 'cover/' + coverName;
      archive.addFile(ArchiveFile(archivePath, coverBytes.length, coverBytes));
      coverManifest = {
        'file_name': coverName,
        'mime_type': coverMime,
        'size_bytes': coverBytes.length,
        'checksum': coverChecksum,
        'archive_path': archivePath,
      };
    }
    for (final id in ids) {
      final attachment = byId[id];
      if (attachment == null || attachment.deletedAt != null) {
        throw StateError('مرجع مرفق في Markdown لا يملك ملفًا صالحًا: ' + id);
      }
      final path = await _fileStore.resolveExistingManagedFile(
        attachment.localPath,
        pageId: page.id,
      );
      if (path == null)
        throw StateError('ملف مرفق مفقود أو غير آمن: ' + attachment.fileName);
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty || bytes.length > NoteFileStore.maxAttachmentBytes)
        throw StateError('حجم المرفق غير صالح للتصدير.');
      expandedSize += bytes.length;
      if (expandedSize > maxBundleExpandedBytes)
        throw StateError('حجم الحزمة يتجاوز الحد المسموح.');
      final checksum = sha256.convert(bytes).toString();
      if (attachment.checksum != null &&
          attachment.checksum!.isNotEmpty &&
          attachment.checksum != checksum) {
        throw StateError('بصمة المرفق لا تطابق محتواه: ' + attachment.fileName);
      }
      final name = _safeFileName(attachment.fileName);
      final archivePath = 'attachments/' + id + p.extension(name);
      archive.addFile(ArchiveFile(archivePath, bytes.length, bytes));
      manifestAttachments.add({
        'id': id,
        'file_name': name,
        'mime_type': attachment.mimeType,
        'size_bytes': bytes.length,
        'checksum': checksum,
        'archive_path': archivePath,
      });
    }
    final manifestBytes = utf8.encode(
      jsonEncode({
        'schema_version': 3,
        'title': page.title,
        'summary': page.summary,
        'properties_json': page.propertiesJson,
        'source_category_id': page.categoryId,
        'entry_date': page.entryDate == null
            ? null
            : _dateOnly(page.entryDate!),
        'is_pinned': page.isPinned,
        'is_favorite': page.isFavorite,
        'sort_order': page.sortOrder,
        'created_at': page.createdAt.toIso8601String(),
        'updated_at': page.updatedAt.toIso8601String(),
        'archived_at': page.archivedAt?.toIso8601String(),
        'cover': coverManifest,
        'attachments': manifestAttachments,
      }),
    );
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
    final encoded = ZipEncoder().encode(archive);
    if (encoded.isEmpty || encoded.length > maxBundleBytes)
      throw StateError('تعذر إنشاء حزمة بحجم صالح.');
    final directory = await _exportDirectory();
    final file = File(
      p.join(directory.path, _safeName(page.title) + '.obsbundle'),
    );
    await file.writeAsBytes(encoded, flush: true);
    return file;
  }

  Future<NoteImportResult> importMarkdown({
    required List<int> bytes,
    required String categoryId,
    required String title,
    String? summary,
  }) async {
    if (bytes.isEmpty || bytes.length > maxMarkdownBytes)
      throw const FormatException('ملف Markdown فارغ أو يتجاوز الحد.');
    var markdown = utf8.decode(bytes, allowMalformed: false);
    if (markdown.startsWith('\uFEFF')) markdown = markdown.substring(1);
    final page = await _repository.createPage(
      categoryId: categoryId,
      title: title,
      summary: summary,
      contentMd: markdown,
    );
    final warnings = <String>[];
    if (markdown.contains('observant-attachment://'))
      warnings.add(
        'توجد مراجع مرفقات بلا ملفات مرفقة؛ احتُفظ بالمراجع كما هي.',
      );
    if (RegExp(r'https?://').hasMatch(markdown))
      warnings.add(
        'احتُفظ بالروابط الخارجية كما هي ولم يتم تنزيل موارد من الإنترنت.',
      );
    return NoteImportResult(page: page, warnings: warnings);
  }

  Future<NoteImportResult> importBundle({
    required List<int> bytes,
    required String categoryId,
  }) async {
    if (bytes.isEmpty || bytes.length > maxBundleBytes)
      throw const FormatException('حجم الحزمة غير صالح.');
    _preflightZip(bytes);
    final decoded = ZipDecoder().decodeBytes(bytes);
    if (decoded.files.length > maxBundleEntries)
      throw const FormatException('عدد ملفات الحزمة يتجاوز الحد.');
    final files = <String, List<int>>{};
    var expandedSize = 0;
    for (final entry in decoded.files) {
      final rawName = entry.name;
      if (rawName.endsWith('/')) {
        _validateArchivePath(rawName.substring(0, rawName.length - 1));
        continue;
      }
      final name = _validateArchivePath(rawName);
      if (!entry.isFile) throw FormatException('عنصر غير مدعوم: ' + name);
      if (files.containsKey(name)) throw FormatException('ملف مكرر: ' + name);
      if (name != 'manifest.json' &&
          name != 'content.md' &&
          !name.startsWith('attachments/') &&
          !name.startsWith('cover/')) {
        throw FormatException('مسار غير متوقع: ' + name);
      }
      if (entry.size < 0 || entry.size > maxBundleExpandedBytes)
        throw const FormatException('حجم عنصر غير صالح.');
      expandedSize += entry.size;
      if (expandedSize > maxBundleExpandedBytes)
        throw const FormatException('الحجم بعد فك الضغط يتجاوز الحد.');
      final content = entry.content;
      if (content.length != entry.size) {
        throw FormatException(
          'حجم الملف بعد فك الضغط لا يطابق بيانات ZIP: ' + name,
        );
      }
      files[name] = content;
    }
    final manifestBytes = files['manifest.json'];
    final contentBytes = files['content.md'];
    if (manifestBytes == null || contentBytes == null)
      throw const FormatException('الحزمة تفتقد manifest.json أو content.md.');
    if (manifestBytes.length > 1024 * 1024 ||
        contentBytes.length > maxMarkdownBytes)
      throw const FormatException('بيانات الحزمة تتجاوز الحدود.');
    final manifest = jsonDecode(
      utf8.decode(manifestBytes, allowMalformed: false),
    );
    if (manifest is! Map ||
        (manifest['schema_version'] != 1 &&
            manifest['schema_version'] != 2 &&
            manifest['schema_version'] != 3)) {
      throw const FormatException('إصدار manifest غير مدعوم.');
    }
    final rawTitle = manifest['title'];
    final rawSummary = manifest['summary'];
    final rawPropertiesJson = manifest['properties_json'];
    if ((rawTitle != null && rawTitle is! String) ||
        (rawSummary != null && rawSummary is! String) ||
        (rawPropertiesJson != null && rawPropertiesJson is! String)) {
      throw const FormatException('Metadata النصية في manifest غير صالحة.');
    }
    final importedTitle = rawTitle as String? ?? 'Imported note';
    final importedSummary = rawSummary as String?;
    final rawCover = manifest['cover'];
    if (rawCover != null && rawCover is! Map) {
      throw const FormatException('بيانات غلاف الحزمة غير صالحة.');
    }
    final rawAttachments = manifest['attachments'] ?? const [];
    if (rawAttachments is! List)
      throw const FormatException('قائمة المرفقات غير صالحة.');
    var markdown = utf8.decode(contentBytes, allowMalformed: false);
    if (markdown.startsWith('\uFEFF')) markdown = markdown.substring(1);
    final declaredAttachmentIds = <String>{};
    for (final raw in rawAttachments) {
      if (raw is! Map) {
        throw const FormatException('بيانات مرفق غير صالحة.');
      }
      final rawId = raw['id'];
      if (rawId is! String ||
          !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(rawId) ||
          !declaredAttachmentIds.add(rawId)) {
        throw const FormatException('معرّف مرفق مكرر أو غير صالح.');
      }
    }
    final missingAttachmentIds = _attachmentIds(markdown)
        .difference(declaredAttachmentIds);
    if (missingAttachmentIds.isNotEmpty) {
      throw FormatException(
        'الحزمة تفتقد ملفات المرفقات المشار إليها في content.md: ' +
            missingAttachmentIds.join(', '),
      );
    }
    final propertiesJson =
        rawPropertiesJson as String? ??
        '{"version":1,"aliases":[],"properties":[],"tags":[]}';
    if (jsonDecode(propertiesJson) is! Map) {
      throw const FormatException('خصائص الحزمة غير صالحة.');
    }

    // Version 2 preserves portable organization metadata; version 3 adds
    // the page cover as a separate image asset. Local paths, category IDs,
    // trash state and last-opened timestamps are not restored on another device.
    DateTime? manifestTimestamp(String key, {DateTime? fallback}) {
      final raw = manifest[key];
      if (raw == null) return fallback;
      if (raw is! String) {
        throw FormatException('حقل التاريخ غير صالح في manifest: ' + key);
      }
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) {
        throw FormatException('حقل التاريخ غير صالح في manifest: ' + key);
      }
      return parsed;
    }

    DateTime? manifestEntryDate() {
      final raw = manifest['entry_date'];
      if (raw == null) return null;
      if (raw is! String ||
          raw.length != 10 ||
          raw[4] != '-' ||
          raw[7] != '-') {
        throw const FormatException('تاريخ الملاحظة في manifest غير صالح.');
      }
      final parsed = DateTime.tryParse(raw);
      if (parsed == null || _dateOnly(parsed) != raw) {
        throw const FormatException('تاريخ الملاحظة في manifest غير صالح.');
      }
      return DateTime(parsed.year, parsed.month, parsed.day);
    }

    bool manifestFlag(String key) {
      final raw = manifest[key];
      if (raw == null) return false;
      if (raw is! bool) {
        throw FormatException('قيمة Metadata منطقية غير صالحة: ' + key);
      }
      return raw;
    }

    int manifestSortOrder() {
      final raw = manifest['sort_order'];
      if (raw == null) return 0;
      if (raw is! int || raw < 0) {
        throw const FormatException('ترتيب الملاحظة في manifest غير صالح.');
      }
      return raw;
    }

    final createdAt = manifestTimestamp('created_at') ?? DateTime.now();
    final updatedAt =
        manifestTimestamp('updated_at', fallback: createdAt) ?? createdAt;
    if (updatedAt.isBefore(createdAt)) {
      throw const FormatException('توقيت Metadata في manifest غير متسق.');
    }
    final entryDate = manifestEntryDate();
    final archivedAt = manifestTimestamp('archived_at');
    final isPinned = manifestFlag('is_pinned');
    final isFavorite = manifestFlag('is_favorite');
    final sortOrder = manifestSortOrder();

    final temp = await Directory.systemTemp.createTemp(
      'observant-bundle-import-',
    );
    final pageId = NoteIdGenerator.create('page');
    final storedPaths = <String>[];
    final attachments = <NoteAttachment>[];
    final seenIds = <String>{};
    final seenPaths = <String>{};
    final reboundIds = <String, String>{};
    String? importedCoverPath;
    try {
      if (rawCover != null) {
        final cover = rawCover as Map;
        final rawName = cover['file_name'];
        final rawArchivePath = cover['archive_path'];
        final rawMime = cover['mime_type'];
        if (rawName is! String ||
            rawArchivePath is! String ||
            (rawMime != null && rawMime is! String)) {
          throw const FormatException('بيانات ملف الغلاف النصية غير صالحة.');
        }
        final name = _safeFileName(rawName);
        final archivePath = _validateArchivePath(rawArchivePath);
        if (!archivePath.startsWith('cover/') ||
            archivePath.split('/').length != 2 ||
            archivePath != 'cover/' + name ||
            !seenPaths.add(archivePath)) {
          throw const FormatException('مسار غلاف الحزمة غير صالح.');
        }
        final coverBytes = files[archivePath];
        if (coverBytes == null ||
            coverBytes.isEmpty ||
            coverBytes.length > NoteFileStore.maxImageBytes) {
          throw const FormatException('ملف غلاف مفقود أو يتجاوز الحد.');
        }
        final size = cover['size_bytes'];
        if (size is! int || size != coverBytes.length) {
          throw const FormatException('حجم الغلاف لا يطابق manifest.');
        }
        final checksum = sha256.convert(coverBytes).toString();
        final expectedChecksum = cover['checksum'];
        if (expectedChecksum is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedChecksum) ||
            expectedChecksum != checksum) {
          throw const FormatException('فشلت مطابقة بصمة الغلاف.');
        }
        final mime = rawMime as String? ?? NoteFileStore.mimeTypeForName(name);
        if (mime == null || !mime.startsWith('image/')) {
          throw const FormatException('نوع ملف الغلاف غير مدعوم.');
        }
        final tempCover = File(p.join(temp.path, 'cover-' + name));
        await tempCover.writeAsBytes(coverBytes, flush: true);
        final storedCover = await _fileStore.storePath(
          sourcePath: tempCover.path,
          pageId: pageId,
          folder: 'images',
          originalName: name,
          maxBytes: NoteFileStore.maxImageBytes,
        );
        storedPaths.add(storedCover.path);
        importedCoverPath = storedCover.path;
      }

      for (final raw in rawAttachments) {
        if (raw is! Map) throw const FormatException('بيانات مرفق غير صالحة.');
        final oldId = raw['id']?.toString() ?? '';
        if (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(oldId) ||
            !seenIds.add(oldId))
          throw const FormatException('معرّف مرفق مكرر أو غير صالح.');
        final rawName = raw['file_name'];
        final rawArchivePath = raw['archive_path'];
        final rawMime = raw['mime_type'];
        if (rawName is! String ||
            rawArchivePath is! String ||
            (rawMime != null && rawMime is! String)) {
          throw const FormatException(
            'بيانات المرفق النصية في manifest غير صالحة.',
          );
        }
        final name = _safeFileName(rawName);
        final archivePath = _validateArchivePath(rawArchivePath);
        if (!archivePath.startsWith('attachments/') ||
            archivePath.split('/').length != 2 ||
            !seenPaths.add(archivePath)) {
          throw const FormatException('مسار المرفق داخل الحزمة غير صالح.');
        }
        final expectedArchivePath =
            'attachments/' +
            oldId +
            p.extension(_safeFileName(raw['file_name']?.toString() ?? ''));
        if (archivePath != expectedArchivePath) {
          throw const FormatException('مسار المرفق لا يطابق معرّفه واسمه.');
        }
        final fileBytes = files[archivePath];
        if (fileBytes == null ||
            fileBytes.isEmpty ||
            fileBytes.length > NoteFileStore.maxAttachmentBytes)
          throw const FormatException('ملف مرفق مفقود أو يتجاوز الحد.');
        if (!_attachmentIds(markdown).contains(oldId)) {
          throw const FormatException(
            'الحزمة تحتوي مرفقًا غير مستخدم في content.md.',
          );
        }
        final size = raw['size_bytes'];
        if (size is! int || size != fileBytes.length) {
          throw const FormatException('حجم المرفق لا يطابق manifest.');
        }
        final checksum = sha256.convert(fileBytes).toString();
        final expectedChecksum = raw['checksum'];
        if (expectedChecksum is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedChecksum) ||
            expectedChecksum != checksum) {
          throw const FormatException('فشلت مطابقة بصمة المرفق.');
        }
        final mime = rawMime as String? ?? NoteFileStore.mimeTypeForName(name);
        final newId = NoteIdGenerator.create('attachment');
        final tempFile = File(p.join(temp.path, newId + '-' + name));
        await tempFile.writeAsBytes(fileBytes, flush: true);
        final image = mime?.startsWith('image/') ?? false;
        final stored = await _fileStore.storePath(
          sourcePath: tempFile.path,
          pageId: pageId,
          folder: image ? 'images' : 'attachments',
          originalName: name,
          maxBytes: image
              ? NoteFileStore.maxImageBytes
              : NoteFileStore.maxAttachmentBytes,
        );
        storedPaths.add(stored.path);
        final now = DateTime.now();
        attachments.add(
          NoteAttachment(
            id: newId,
            pageId: pageId,
            fileName: name,
            mimeType: mime,
            localPath: stored.path,
            sizeBytes: stored.sizeBytes,
            checksum: stored.checksum,
            createdAt: now,
            updatedAt: now,
          ),
        );
        reboundIds[oldId] = newId;
      }
      // Rewrite only parsed Markdown destinations. Literal examples inside
      // fenced/inline code and comments are not attachment references.
      final referencesToRebind =
          _attachmentReferences(markdown)
              .where((reference) => reboundIds.containsKey(reference.targetId))
              .toList(growable: false)
            ..sort((a, b) => b.range.start.compareTo(a.range.start));
      for (final reference in referencesToRebind) {
        final replacement =
            'observant-attachment://' + reboundIds[reference.targetId]!;
        markdown = markdown.replaceRange(
          reference.range.start,
          reference.range.end,
          replacement,
        );
      }
      final referencedIds = _attachmentIds(markdown);
      final unresolved = referencedIds
          .where((id) => !attachments.any((item) => item.id == id))
          .toSet();
      if (unresolved.isNotEmpty) {
        throw FormatException(
          'تعذر إعادة ربط مرفقات الحزمة: ' + unresolved.join(', '),
        );
      }
      final expectedArchivePaths = <String>{
        'manifest.json',
        'content.md',
        ...seenPaths,
      };
      final unexpectedFiles = files.keys
          .where((name) => !expectedArchivePaths.contains(name))
          .toList(growable: false);
      if (unexpectedFiles.isNotEmpty) {
        throw FormatException(
          'الحزمة تحتوي ملفات غير معرفة في manifest: ' +
              unexpectedFiles.join(', '),
        );
      }
      final page = await _repository.createPageWithAttachments(
        pageId: pageId,
        categoryId: categoryId,
        title: importedTitle,
        summary: importedSummary,
        propertiesJson: propertiesJson,
        contentMd: markdown,
        entryDate: entryDate,
        isPinned: isPinned,
        isFavorite: isFavorite,
        sortOrder: sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt,
        archivedAt: archivedAt,
        coverLocalPath: importedCoverPath,
        attachments: attachments,
      );
      final warnings = RegExp(r'https?://').hasMatch(markdown)
          ? <String>[
              'احتُفظ بالروابط الخارجية كما هي ولم يتم تنزيل موارد من الإنترنت.',
            ]
          : <String>[];
      return NoteImportResult(page: page, warnings: warnings);
    } catch (_) {
      for (final path in storedPaths) {
        try {
          await _fileStore.deleteManagedFile(path, pageId: pageId);
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  /// Rejects ZIP structures with unsafe declared sizes before the archive
  /// decoder is allowed to allocate expanded entry contents. ZIP64 and
  /// encrypted/multi-disk archives are intentionally unsupported.
  static void _preflightZip(List<int> bytes) {
    if (bytes.length < 22) throw const FormatException('بنية ZIP غير مكتملة.');
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    int u16(int offset) => data.getUint16(offset, Endian.little);
    int u32(int offset) => data.getUint32(offset, Endian.little);

    final searchStart = (bytes.length - 22 - 65535).clamp(0, bytes.length);
    var endRecord = -1;
    for (var offset = bytes.length - 22; offset >= searchStart; offset--) {
      if (u32(offset) == 0x06054b50 &&
          offset + 22 + u16(offset + 20) == bytes.length) {
        endRecord = offset;
        break;
      }
    }
    if (endRecord < 0)
      throw const FormatException('تعذر العثور على نهاية حزمة ZIP.');

    final disk = u16(endRecord + 4);
    final centralDisk = u16(endRecord + 6);
    final diskEntries = u16(endRecord + 8);
    final entryCount = u16(endRecord + 10);
    final centralSize = u32(endRecord + 12);
    final centralOffset = u32(endRecord + 16);
    if (disk != 0 ||
        centralDisk != 0 ||
        diskEntries != entryCount ||
        entryCount == 0xffff ||
        centralSize == 0xffffffff ||
        centralOffset == 0xffffffff ||
        entryCount > maxBundleEntries ||
        centralOffset + centralSize > endRecord) {
      throw const FormatException(
        'بنية ZIP متعددة الأقراص أو ZIP64 أو غير آمنة.',
      );
    }

    var cursor = centralOffset;
    var expandedTotal = 0;
    for (var index = 0; index < entryCount; index++) {
      if (cursor + 46 > endRecord || u32(cursor) != 0x02014b50) {
        throw const FormatException('فهرس ملفات ZIP غير صالح.');
      }
      final flags = u16(cursor + 8);
      final method = u16(cursor + 10);
      final compressedSize = u32(cursor + 20);
      final expandedSize = u32(cursor + 24);
      final nameLength = u16(cursor + 28);
      final extraLength = u16(cursor + 30);
      final commentLength = u16(cursor + 32);
      final startDisk = u16(cursor + 34);
      final localOffset = u32(cursor + 42);
      final entryEnd = cursor + 46 + nameLength + extraLength + commentLength;
      if (entryEnd > centralOffset + centralSize ||
          nameLength == 0 ||
          (flags & 0x0001) != 0 ||
          (method != 0 && method != 8) ||
          startDisk != 0 ||
          compressedSize == 0xffffffff ||
          expandedSize == 0xffffffff ||
          localOffset == 0xffffffff ||
          expandedSize > maxBundleExpandedBytes ||
          compressedSize > maxBundleBytes) {
        throw const FormatException(
          'عنصر ZIP مشفر أو غير مدعوم أو يتجاوز الحدود.',
        );
      }
      expandedTotal += expandedSize;
      if (expandedTotal > maxBundleExpandedBytes) {
        throw const FormatException('الحجم المعلن بعد فك ضغط ZIP يتجاوز الحد.');
      }

      final localHeaderEnd = localOffset + 30;
      if (localHeaderEnd > centralOffset || u32(localOffset) != 0x04034b50) {
        throw const FormatException('رأس ملف ZIP المحلي غير صالح.');
      }
      final localNameLength = u16(localOffset + 26);
      final localExtraLength = u16(localOffset + 28);
      final dataStart = localHeaderEnd + localNameLength + localExtraLength;
      if (localNameLength != nameLength ||
          dataStart + compressedSize > centralOffset) {
        throw const FormatException('حدود بيانات عنصر ZIP غير صالحة.');
      }
      for (var nameIndex = 0; nameIndex < nameLength; nameIndex++) {
        if (bytes[cursor + 46 + nameIndex] !=
            bytes[localHeaderEnd + nameIndex]) {
          throw const FormatException('اسم ملف ZIP غير متطابق بين الرؤوس.');
        }
      }
      final rawName = utf8.decode(
        bytes.sublist(cursor + 46, cursor + 46 + nameLength),
        allowMalformed: false,
      );
      final normalizedName = rawName.endsWith('/')
          ? rawName.substring(0, rawName.length - 1)
          : rawName;
      _validateArchivePath(normalizedName);
      cursor = entryEnd;
    }
    if (cursor != centralOffset + centralSize) {
      throw const FormatException('حجم فهرس ZIP لا يطابق عناصره.');
    }
  }

  static String _dateOnly(DateTime value) {
    final year = value.year.toString().padLeft(4, '0');
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  Future<Directory> _exportDirectory() async {
    final directory =
        await (_exportDirectoryProvider?.call() ?? getTemporaryDirectory());
    await directory.create(recursive: true);
    return directory;
  }

  String _safeName(String value) {
    final normalized = value.trim().isEmpty ? 'observant-note' : value.trim();
    final safe = normalized
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe.length > 70 ? safe.substring(0, 70) : safe;
  }

  String _safeFileName(String value) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains('\\') ||
        value.contains('\u0000') ||
        p.basename(value) != value) {
      throw const FormatException('اسم ملف المرفق غير صالح.');
    }
    return value;
  }

  static String _validateArchivePath(String value) {
    if (value.isEmpty ||
        value.contains('\\') ||
        value.startsWith('/') ||
        value.contains(':') ||
        value.contains('\u0000')) {
      throw FormatException('مسار غير آمن داخل الحزمة: ' + value);
    }
    if (value
        .split('/')
        .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw FormatException('مسار غير آمن داخل الحزمة: ' + value);
    }
    return value;
  }
}
