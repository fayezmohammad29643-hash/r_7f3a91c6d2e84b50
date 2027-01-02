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
    'generated/mermaid.LICENSE.txt': utf8.encode(mermaidLicense),
  };

  Map<String, dynamic> manifestFor(Map<String, List<int>> eagerFiles) {
    final allFiles = <String, List<int>>{
      ...eagerFiles,
      'generated/mermaid.runtime.js': utf8.encode(mermaidRuntime),
    };
    return {
      'schemaVersion': 1,
      'protocolVersion': 1,
      'package': {
        'name': NoteEditorAssetManifest.packageName,
        'version': NoteEditorAssetManifest.packageVersion,
      },
      'entrypoint': 'index.html',
      'assets': {
        for (final entry in allFiles.entries)
          entry.key: {
            'sizeBytes': entry.value.length,
            'sha256': sha256.convert(entry.value).toString(),
          },
      },
    };
  }

  group('NoteEditorAssetManifest', () {
    test(
      'verifies the manifest and eager hashes from Flutter AssetBundle',
      () async {
        await NoteEditorAssetManifest.verify(rootBundle);
      },
    );

    test('accepts the exact asset manifest while loading only eager bytes', () {
      final files = bytes();
      final manifest = manifestFor(files);

      expect(
        NoteEditorAssetManifest.eagerAssetPaths,
        isNot(contains('generated/mermaid.runtime.js')),
      );
      expect(
        NoteEditorAssetManifest.lazyAssetPaths,
        contains('generated/mermaid.runtime.js'),
      );
      NoteEditorAssetManifest.validate(manifest: manifest, assetBytes: files);
    });

    test('validates Mermaid bytes only when the lazy asset is requested', () {
      final files = bytes();
      final manifest = manifestFor(files);

      expect(
        () => NoteEditorAssetManifest.validateLazyAsset(
          manifest: manifest,
          path: 'generated/mermaid.runtime.js',
          bytes: utf8.encode(mermaidRuntime),
        ),
        returnsNormally,
      );
    });

    test('rejects tampered bytes for a lazy Mermaid runtime asset', () {
      final files = bytes();
      final manifest = manifestFor(files);

      expect(
        () => NoteEditorAssetManifest.validateLazyAsset(
          manifest: manifest,
          path: 'generated/mermaid.runtime.js',
          bytes: utf8.encode('$mermaidRuntime tampered'),
        ),
        throwsFormatException,
      );
    });

    test(
      'rejects a lazy verification request for an eager or unknown path',
      () {
        final files = bytes();
        final manifest = manifestFor(files);

        expect(
          () => NoteEditorAssetManifest.validateLazyAsset(
            manifest: manifest,
            path: 'generated/editor.bundle.js',
            bytes: files['generated/editor.bundle.js']!,
          ),
          throwsFormatException,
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

    test(
      'rejects any eager asset whose bytes do not match its manifest hash',
      () {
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
      },
    );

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
