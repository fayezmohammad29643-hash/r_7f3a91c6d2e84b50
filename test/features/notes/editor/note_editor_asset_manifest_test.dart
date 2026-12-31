import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/note_editor_asset_manifest.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const editorHtml = '<!doctype html><title>editor</title>';
  const editorBundle = 'window.ObservantCodeMirrorProtocolVersion = 1;';
  const editorCss = ':root { color-scheme: light; }';
  const mermaidRuntime = 'window.ObservantMermaidRuntime = {};';
  const mermaidLicense = 'MIT License';

  Map<String, List<int>> bytes() => {
    'index.html': utf8.encode(editorHtml),
    'generated/editor.bundle.js': utf8.encode(editorBundle),
    'generated/editor.css': utf8.encode(editorCss),
    'generated/mermaid.runtime.js': utf8.encode(mermaidRuntime),
    'generated/mermaid.LICENSE.txt': utf8.encode(mermaidLicense),
  };

  Map<String, dynamic> manifestFor(Map<String, List<int>> files) => {
    'schemaVersion': 1,
    'protocolVersion': 1,
    'package': {
      'name': NoteEditorAssetManifest.packageName,
      'version': NoteEditorAssetManifest.packageVersion,
    },
    'entrypoint': 'index.html',
    'assets': {
      for (final entry in files.entries)
        entry.key: {
          'sizeBytes': entry.value.length,
          'sha256': sha256.convert(entry.value).toString(),
        },
    },
  };

  group('NoteEditorAssetManifest', () {
    test('verifies the manifest and hashes from Flutter AssetBundle', () async {
      await NoteEditorAssetManifest.verify(rootBundle);
    });

    test(
      'accepts the exact versioned asset set with matching SHA-256 values',
      () {
        final files = bytes();
        NoteEditorAssetManifest.validate(
          manifest: manifestFor(files),
          assetBytes: files,
        );
      },
    );

    test('rejects a protocol version that differs from the host contract', () {
      final files = bytes();
      final manifest = manifestFor(files)..['protocolVersion'] = 2;

      expect(
        () => NoteEditorAssetManifest.validate(
          manifest: manifest,
          assetBytes: files,
        ),
        throwsFormatException,
      );
    });

    test('rejects any asset whose bytes do not match its manifest hash', () {
      final files = bytes();
      final manifest = manifestFor(files);
      files['generated/editor.bundle.js'] = utf8.encode(
        '$editorBundle tampered',
      );

      expect(
        () => NoteEditorAssetManifest.validate(
          manifest: manifest,
          assetBytes: files,
        ),
        throwsFormatException,
      );
    });

    test('rejects additional asset paths outside the host allowlist', () {
      final files = bytes();
      final manifest = manifestFor(files);
      (manifest['assets'] as Map<String, dynamic>)['unexpected.js'] = {
        'sizeBytes': 1,
        'sha256': '0' * 64,
      };

      expect(
        () => NoteEditorAssetManifest.validate(
          manifest: manifest,
          assetBytes: files,
        ),
        throwsFormatException,
      );
    });
  });
}
