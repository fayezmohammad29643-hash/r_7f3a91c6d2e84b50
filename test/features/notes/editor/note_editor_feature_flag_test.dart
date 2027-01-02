import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/note_editor_feature_flag.dart';

void main() {
  group('NoteEditorFeatureFlag', () {
    test('does not opt in unless the build explicitly requests CodeMirror', () {
      expect(
        NoteEditorFeatureFlag.resolveCodeMirrorEnabled(
          optedInByBuild: false,
          isReleaseBuild: false,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('allows explicit opt-in for non-release QA builds', () {
      expect(
        NoteEditorFeatureFlag.resolveCodeMirrorEnabled(
          optedInByBuild: true,
          isReleaseBuild: false,
          platform: TargetPlatform.android,
        ),
        isTrue,
      );
    });

    test('fails closed for release builds even when the define is supplied', () {
      expect(
        NoteEditorFeatureFlag.resolveCodeMirrorEnabled(
          optedInByBuild: true,
          isReleaseBuild: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('does not enable CodeMirror on a platform outside the verified Android target', () {
      expect(
        NoteEditorFeatureFlag.resolveCodeMirrorEnabled(
          optedInByBuild: true,
          isReleaseBuild: false,
          platform: TargetPlatform.iOS,
        ),
        isFalse,
      );
    });

    test('does not enable CodeMirror in a release build without the define', () {
      expect(
        NoteEditorFeatureFlag.resolveCodeMirrorEnabled(
          optedInByBuild: false,
          isReleaseBuild: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });
  });
}
