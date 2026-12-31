import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Validates the local editor package without eagerly loading Mermaid's
/// multi-megabyte runtime. The runtime bytes are verified by Android only
/// when WebView requests the exact lazy asset path.
class NoteEditorAssetManifest {
  NoteEditorAssetManifest._();

  static const packageName = 'observant-notes-codemirror6-editor-assets';
  static const packageVersion = '0.2.0';
  static const schemaVersion = 1;
  static const protocolVersion = 1;
  static const manifestAsset = 'assets/notes_editor/codemirror6/manifest.json';
  static const _assetRoot = 'assets/notes_editor/codemirror6/';
  static const _maxManifestBytes = 32 * 1024;
  static const _maxAssetBytes = 8 * 1024 * 1024;

  /// Assets required before the WebView can initialize.
  static const eagerAssetPaths = <String>[
    'index.html',
    'generated/editor.bundle.js',
    'generated/editor.css',
    'generated/mermaid.LICENSE.txt',
  ];

  /// Large optional runtime assets verified at the point of native delivery.
  static const lazyAssetPaths = <String>[
    'generated/mermaid.runtime.js',
  ];

  /// Complete, exact asset set permitted by the versioned package manifest.
  static const assetPaths = <String>[
    ...eagerAssetPaths,
    ...lazyAssetPaths,
  ];

  /// Loads the manifest and only the small assets needed to start CodeMirror.
  ///
  /// The Mermaid runtime remains unread until Android receives its exact
  /// same-origin WebView resource request and verifies its SHA-256 digest.
  static Future<void> verify(AssetBundle bundle) async {
    final rawManifest = await bundle.loadString(manifestAsset);
    if (utf8.encode(rawManifest).length > _maxManifestBytes) {
      throw const FormatException('note_editor_manifest_too_large');
    }

    final decoded = jsonDecode(rawManifest);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('note_editor_manifest_invalid_root');
    }

    final assetBytes = <String, List<int>>{};
    for (final path in eagerAssetPaths) {
      final data = await bundle.load('$_assetRoot$path');
      assetBytes[path] = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
    }
    validate(manifest: decoded, assetBytes: assetBytes);
  }

  /// Validates manifest metadata and the eager bytes supplied by the caller.
  static void validate({
    required Map<String, dynamic> manifest,
    required Map<String, List<int>> assetBytes,
  }) {
    final assets = _validateManifest(manifest);
    if (assetBytes.length != eagerAssetPaths.length ||
        eagerAssetPaths.any((path) => !assetBytes.containsKey(path))) {
      throw const FormatException('note_editor_manifest_eager_asset_set_mismatch');
    }

    for (final path in eagerAssetPaths) {
      _validateAssetBytes(path, assets[path], assetBytes[path]!);
    }
  }

  /// Validates a lazy asset after its bytes have been requested.
  ///
  /// Android performs the equivalent check before returning Mermaid's bytes
  /// to WebView; this method keeps the same contract independently testable.
  static void validateLazyAsset({
    required Map<String, dynamic> manifest,
    required String path,
    required List<int> bytes,
  }) {
    if (!lazyAssetPaths.contains(path)) {
      throw FormatException('note_editor_asset_not_lazy:$path');
    }
    final assets = _validateManifest(manifest);
    _validateAssetBytes(path, assets[path], bytes);
  }

  static Map<String, dynamic> _validateManifest(
    Map<String, dynamic> manifest,
  ) {
    if (manifest['schemaVersion'] != schemaVersion ||
        manifest['protocolVersion'] != protocolVersion ||
        manifest['entrypoint'] != 'index.html') {
      throw const FormatException('note_editor_manifest_version_mismatch');
    }

    final package = manifest['package'];
    if (package is! Map<String, dynamic> ||
        package['name'] != packageName ||
        package['version'] != packageVersion) {
      throw const FormatException('note_editor_manifest_package_mismatch');
    }

    final assets = manifest['assets'];
    if (assets is! Map<String, dynamic> ||
        assets.length != assetPaths.length ||
        assetPaths.any((path) => !assets.containsKey(path))) {
      throw const FormatException('note_editor_manifest_asset_set_mismatch');
    }

    for (final path in assetPaths) {
      final entry = assets[path];
      if (entry is! Map<String, dynamic>) {
        throw FormatException('note_editor_manifest_entry_invalid:$path');
      }
      final sizeBytes = entry['sizeBytes'];
      final expectedSha256 = entry['sha256'];
      if (sizeBytes is! int ||
          sizeBytes <= 0 ||
          sizeBytes > _maxAssetBytes ||
          expectedSha256 is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha256)) {
        throw FormatException(
          'note_editor_manifest_size_or_hash_invalid:$path',
        );
      }
    }
    return assets;
  }

  static void _validateAssetBytes(
    String path,
    dynamic entry,
    List<int> bytes,
  ) {
    if (entry is! Map<String, dynamic>) {
      throw FormatException('note_editor_manifest_entry_invalid:$path');
    }
    final sizeBytes = entry['sizeBytes'];
    final expectedSha256 = entry['sha256'];
    if (sizeBytes is! int ||
        sizeBytes <= 0 ||
        sizeBytes > _maxAssetBytes ||
        bytes.isEmpty ||
        bytes.length != sizeBytes ||
        expectedSha256 is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha256)) {
      throw FormatException(
        'note_editor_manifest_size_or_hash_invalid:$path',
      );
    }
    final actualSha256 = sha256.convert(bytes).toString();
    if (actualSha256 != expectedSha256) {
      throw FormatException('note_editor_asset_hash_mismatch:$path');
    }
  }
}
