import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_image_transform.dart';

void main() {
  group('NoteImageTransform', () {
    test('scales image width within safe limits', () {
      expect(
        NoteImageTransform.scaledWidth(startingWidth: 320, scale: 1.5),
        480,
      );
      expect(
        NoteImageTransform.scaledWidth(startingWidth: 320, scale: 0.1),
        NoteImageTransform.minWidth,
      );
      expect(
        NoteImageTransform.scaledWidth(
          startingWidth: 320,
          scale: 10,
          max: 600,
        ),
        600,
      );
    });

    test('normalizes rotation to a single turn', () {
      expect(
        NoteImageTransform.rotatedAngle(startingAngle: 0, rotationDelta: math.pi),
        closeTo(-math.pi, 0.0001),
      );
      expect(
        NoteImageTransform.rotatedAngle(
          startingAngle: math.pi * 1.5,
          rotationDelta: math.pi,
        ),
        closeTo(math.pi / 2, 0.0001),
      );
    });

    test('clamps image movement on both axes', () {
      expect(
        NoteImageTransform.clampedOffset(
          offset: const Offset(22, -400),
          maxHorizontal: 36,
        ),
        const Offset(22, -240),
      );
      expect(
        NoteImageTransform.clampedOffset(
          offset: const Offset(-80, 90),
          maxHorizontal: 24,
        ),
        const Offset(-24, 90),
      );
    });

    test('writes display transforms without dropping attachment metadata', () {
      final result = NoteImageTransform.applyToData(
        original: const {
          'attachment_id': 'attachment-1',
          'local_path': '/local/photo.png',
          'image_aspect_ratio': 1.5,
        },
        width: 450,
        rotation: math.pi / 4,
        offsetX: 28,
        offsetY: -46,
      );

      expect(result['canvas_width'], 450);
      expect(result['canvas_rotation'], closeTo(math.pi / 4, 0.0001));
      expect(result['attachment_id'], 'attachment-1');
      expect(result['local_path'], '/local/photo.png');
      expect(result['image_aspect_ratio'], 1.5);
      expect(result['canvas_offset_x'], 28);
      expect(result['canvas_offset_y'], -46);
    });
  });
}
