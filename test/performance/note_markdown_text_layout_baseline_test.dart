import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'records TextPainter layout observations for the canonical Phase 5 fixture',
    () {
      final fixture = File(
        'docs/testing/fixtures/markdown-editor-phase-5-baseline.md',
      );
      expect(
        fixture.existsSync(),
        isTrue,
        reason: 'The committed Phase 5 fixture is required.',
      );

      final source = fixture.readAsStringSync();
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);

      final displayText = document.state.positionMap.displayText;
      expect(source.length, greaterThan(30000));
      expect(displayText, isNotEmpty);

      const warmups = 2;
      const samples = 6;
      const layoutWidth = 324.0;
      const textStyle = TextStyle(fontSize: 16, height: 1.65);

      TextPainter createPainter() => TextPainter(
        text: TextSpan(text: displayText, style: textStyle),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      );

      for (var index = 0; index < warmups; index++) {
        final painter = createPainter();
        painter.layout(maxWidth: layoutWidth);
        expect(painter.computeLineMetrics(), isNotEmpty);
        painter.dispose();
      }

      final durationsMicros = <int>[];
      var lineCount = 0;
      var laidOutHeight = 0.0;
      var laidOutWidth = 0.0;

      for (var index = 0; index < samples; index++) {
        final painter = createPainter();
        final timer = Stopwatch()..start();
        painter.layout(maxWidth: layoutWidth);
        timer.stop();

        final lines = painter.computeLineMetrics();
        durationsMicros.add(timer.elapsedMicroseconds);
        lineCount = lines.length;
        laidOutHeight = painter.height;
        laidOutWidth = painter.width;
        painter.dispose();
      }

      final sorted = List<int>.of(durationsMicros)..sort();
      int percentile(double fraction) {
        final index = ((sorted.length * fraction).ceil() - 1)
            .clamp(0, sorted.length - 1)
            .toInt();
        return sorted[index];
      }

      expect(lineCount, greaterThan(0));
      expect(laidOutHeight.isFinite, isTrue);
      expect(laidOutWidth.isFinite, isTrue);

      // ignore: avoid_print
      print(
        'MARKDOWN_TEXT_LAYOUT_BASELINE ' +
            jsonEncode({
              'fixture': 'markdown-editor-phase-5-baseline.md',
              'source_utf16_units': source.length,
              'projected_display_utf16_units': displayText.length,
              'layout_width_logical_px': layoutWidth,
              'font_size_logical_px': textStyle.fontSize,
              'line_height_multiplier': textStyle.height,
              'line_count': lineCount,
              'laid_out_width_logical_px': laidOutWidth,
              'laid_out_height_logical_px': laidOutHeight,
              'warmup_count': warmups,
              'sample_count': samples,
              'layout_duration_us': {
                'min': sorted.first,
                'p50': percentile(.50),
                'p95': percentile(.95),
                'max': sorted.last,
                'mean':
                    (sorted.fold<int>(0, (sum, value) => sum + value) /
                            sorted.length)
                        .round(),
                'samples': durationsMicros,
              },
              'measurement_scope':
                  'TextPainter.layout only; excludes widget build, EditableText, raster, GPU and device memory.',
              'environment_scope':
                  'Flutter test VM observation; not a physical-device Profile measurement.',
            }),
      );
    },
  );
}
