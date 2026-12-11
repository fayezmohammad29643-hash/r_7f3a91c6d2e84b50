import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_file_store.dart';

void main() {
  group('NoteFileStore', () {
    test('formats attachment sizes for display', () {
      expect(NoteFileStore.formatBytes(0), '0 B');
      expect(NoteFileStore.formatBytes(512), '512 B');
      expect(NoteFileStore.formatBytes(1024), '1.0 KB');
      expect(NoteFileStore.formatBytes(1024 * 1024), '1.0 MB');
      expect(NoteFileStore.formatBytes(1024 * 1024 * 1024), '1.00 GB');
    });

    test('recognizes common image and document MIME types', () {
      expect(NoteFileStore.mimeTypeForName('cover.JPEG'), 'image/jpeg');
      expect(NoteFileStore.mimeTypeForName('diagram.webp'), 'image/webp');
      expect(NoteFileStore.mimeTypeForName('vector.svg'), 'image/svg+xml');
      expect(NoteFileStore.mimeTypeForName('research.pdf'), 'application/pdf');
      expect(NoteFileStore.mimeTypeForName('notes.md'), 'text/markdown');
      expect(NoteFileStore.mimeTypeForName('table.csv'), 'text/csv');
      expect(NoteFileStore.mimeTypeForName('archive.7z'), 'application/x-7z-compressed');
      expect(NoteFileStore.mimeTypeForName('recording.wav'), 'audio/wav');
      expect(NoteFileStore.mimeTypeForName('clip.webm'), 'video/webm');
      expect(NoteFileStore.mimeTypeForName('unknown.custom'), isNull);
    });

    test('copies a selected file into app-owned page storage', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-');
      addTearDown(() => temporary.delete(recursive: true));
      final documents = Directory('${temporary.path}${Platform.pathSeparator}documents');
      await documents.create(recursive: true);
      final source = File('${temporary.path}${Platform.pathSeparator}cover.png');
      await source.writeAsBytes([1, 2, 3, 4], flush: true);

      final store = NoteFileStore(documentsDirectory: () async => documents);
      final stored = await store.storePath(
        sourcePath: source.path,
        pageId: 'page_123',
        folder: 'covers',
        originalName: 'cover.png',
      );

      expect(await File(stored.path).exists(), isTrue);
      expect(stored.sizeBytes, 4);
      expect(stored.mimeType, 'image/png');
      expect(stored.checksum, '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a');
      expect(stored.path, contains('notes${Platform.pathSeparator}pages'));

      await store.deleteManagedFile(source.path);
      expect(await source.exists(), isTrue, reason: 'Files outside the managed notes folder must be preserved.');

      await store.deleteManagedFile(stored.path);
      expect(await File(stored.path).exists(), isFalse);
    });

    test('can safely remove files stored under the previous documents root', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-legacy-');
      addTearDown(() => temporary.delete(recursive: true));
      final support = Directory('${temporary.path}${Platform.pathSeparator}support');
      final legacy = Directory('${temporary.path}${Platform.pathSeparator}documents');
      final legacyPage = Directory(
        '${legacy.path}${Platform.pathSeparator}notes${Platform.pathSeparator}pages${Platform.pathSeparator}page_123${Platform.pathSeparator}images',
      );
      final outside = File('${temporary.path}${Platform.pathSeparator}keep-me.png');
      await support.create(recursive: true);
      await legacyPage.create(recursive: true);
      final oldManagedFile = File('${legacyPage.path}${Platform.pathSeparator}old.png');
      await oldManagedFile.writeAsBytes([1, 2, 3], flush: true);
      await outside.writeAsBytes([4, 5, 6], flush: true);

      final store = NoteFileStore(
        documentsDirectory: () async => support,
        legacyDocumentsDirectory: () async => legacy,
      );
      await store.deleteManagedFile(oldManagedFile.path);
      await store.deleteManagedFile(outside.path);

      expect(await oldManagedFile.exists(), isFalse);
      expect(await outside.exists(), isTrue,
          reason: 'Files outside both app-owned note roots must not be deleted.');
    });

    test('stores picked document bytes and enforces attachment size limits', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-');
      addTearDown(() => temporary.delete(recursive: true));
      final documents = Directory('${temporary.path}${Platform.pathSeparator}documents');
      await documents.create(recursive: true);
      final store = NoteFileStore(documentsDirectory: () async => documents);

      final stored = await store.storePlatformFile(
        pickedFile: PlatformFile(
          name: 'research.pdf',
          size: 4,
          bytes: Uint8List.fromList([1, 2, 3, 4]),
        ),
        pageId: 'page_123',
        folder: 'attachments',
        maxBytes: 4,
      );

      expect(await File(stored.path).readAsBytes(), [1, 2, 3, 4]);
      expect(stored.mimeType, 'application/pdf');
      expect(stored.sizeBytes, 4);
      expect(stored.checksum, '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a');

      await expectLater(
        store.storePlatformFile(
          pickedFile: PlatformFile(
            name: 'too-large.pdf',
            size: 5,
            bytes: Uint8List.fromList([1, 2, 3, 4, 5]),
          ),
          pageId: 'page_123',
          folder: 'attachments',
          maxBytes: 4,
        ),
        throwsStateError,
      );
    });

    test('falls back to picker bytes when its reported path is no longer readable', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-fallback-');
      addTearDown(() => temporary.delete(recursive: true));
      final documents = Directory('${temporary.path}${Platform.pathSeparator}documents');
      await documents.create(recursive: true);
      final store = NoteFileStore(documentsDirectory: () async => documents);
      final expected = Uint8List.fromList([7, 6, 5, 4, 3]);

      final stored = await store.storePlatformFile(
        pickedFile: PlatformFile(
          name: 'recovered.pdf',
          size: expected.length,
          path: '${temporary.path}${Platform.pathSeparator}missing-provider-file.pdf',
          bytes: expected,
        ),
        pageId: 'page_123',
        folder: 'attachments',
      );

      expect(await File(stored.path).readAsBytes(), expected);
      expect(stored.sizeBytes, expected.length);
    });

    test('falls back to picker bytes when the provider stream is empty', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-empty-stream-');
      addTearDown(() => temporary.delete(recursive: true));
      final documents = Directory('${temporary.path}${Platform.pathSeparator}documents');
      await documents.create(recursive: true);
      final store = NoteFileStore(documentsDirectory: () async => documents);
      final expected = Uint8List.fromList([2, 4, 6, 8]);

      final stored = await store.storePlatformFile(
        pickedFile: PlatformFile(
          name: 'empty-stream.pdf',
          size: expected.length,
          bytes: expected,
          readStream: Stream<List<int>>.value(const <int>[]),
        ),
        pageId: 'page_123',
        folder: 'attachments',
      );

      expect(await File(stored.path).readAsBytes(), expected);
    });

    test('resolves provider generic MIME values from a known file extension', () {
      expect(
        NoteFileStore.resolveMimeType(
          mimeType: 'application/octet-stream',
          fileName: 'photo.png',
        ),
        'image/png',
      );
      expect(
        NoteFileStore.resolveMimeType(mimeType: '', fileName: 'report.pdf'),
        'application/pdf',
      );
      expect(
        NoteFileStore.resolveMimeType(
          mimeType: 'application/pdf',
          fileName: 'photo.png',
        ),
        'application/pdf',
      );
    });

    test('rejects non-image file types in image and cover storage', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-type-');
      addTearDown(() => temporary.delete(recursive: true));
      final source = File(temporary.path + Platform.pathSeparator + 'report.pdf');
      await source.writeAsBytes([1, 2, 3], flush: true);
      final store = NoteFileStore(documentsDirectory: () async => temporary);
      await expectLater(store.storePath(sourcePath: source.path, pageId: 'page_123', folder: 'images', originalName: 'report.pdf'), throwsStateError);
    });

    test('rejects unsafe page and storage folder identifiers', () async {
      final temporary = await Directory.systemTemp.createTemp('observant-note-files-');
      addTearDown(() => temporary.delete(recursive: true));
      final source = File('${temporary.path}${Platform.pathSeparator}cover.png');
      await source.writeAsBytes([1], flush: true);
      final store = NoteFileStore(documentsDirectory: () async => temporary);

      await expectLater(
        store.storePath(
          sourcePath: source.path,
          pageId: '../escape',
          folder: 'covers',
          originalName: 'cover.png',
        ),
        throwsArgumentError,
      );
      await expectLater(
        store.storePath(
          sourcePath: source.path,
          pageId: 'page_123',
          folder: '../outside',
          originalName: 'cover.png',
        ),
        throwsArgumentError,
      );
    });
  });
}
