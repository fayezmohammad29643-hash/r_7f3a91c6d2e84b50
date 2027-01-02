import 'package:flutter/foundation.dart';

/// Compile-time opt-in for the staged CodeMirror editor on QA builds.
///
/// The flag is intentionally absent from user settings and defaults to false.
/// Profile/debug builds may opt in on designated test devices; release builds
/// always use the Markdown TextField fallback, even if the define is supplied.
abstract final class NoteEditorFeatureFlag {
  static const bool _requestedByBuild = bool.fromEnvironment(
    'OBSERVANT_ENABLE_CODEMIRROR_EDITOR',
    defaultValue: false,
  );

  static bool get isCodeMirrorEnabled => resolveCodeMirrorEnabled(
    optedInByBuild: _requestedByBuild,
    isReleaseBuild: kReleaseMode,
    platform: defaultTargetPlatform,
  );

  /// Pure policy function so the release safety gate is unit-testable.
  static bool resolveCodeMirrorEnabled({
    required bool optedInByBuild,
    required bool isReleaseBuild,
    required TargetPlatform platform,
  }) =>
      optedInByBuild &&
      !isReleaseBuild &&
      platform == TargetPlatform.android;
}
