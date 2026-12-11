// ============================================================================
// FILE: lib/features/settings/widgets/schedule_background_baker.dart
// Description: تطبيق منحنيات الألوان على البكسلات.
// المنحنيات غير خطية ولا يمكن رسمها بـ ColorFilter، لذا:
//  - المعاينة: نسخة مصغّرة (حتى 2048px) تُعالَج في isolate أثناء السحب.
//  - الحفظ: نسخة PNG بدون فقدان (حتى 4096px كأطول ضلع، فصور 4K تبقى كاملة).
// الصورة الأصلية لا تُلمس.
// ============================================================================

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'schedule_background_image.dart';

class _LutJob {
  const _LutJob(this.rgba, this.r, this.g, this.b);
  final Uint8List rgba;
  final Uint8List r;
  final Uint8List g;
  final Uint8List b;
}

Uint8List _applyLuts(_LutJob job) {
  final px = job.rgba;
  final r = job.r;
  final g = job.g;
  final b = job.b;
  for (var i = 0; i + 3 < px.length; i += 4) {
    px[i] = r[px[i]];
    px[i + 1] = g[px[i + 1]];
    px[i + 2] = b[px[i + 2]];
  }
  return px;
}

class ScheduleBackgroundBaker {
  const ScheduleBackgroundBaker._();

  static const int maxBakeSide = 4096;
  static const int previewSide = 2048;

  static Future<ui.Image> _fit(ui.Image src, int maxSide) async {
    final longest = math.max(src.width, src.height);
    if (longest <= maxSide) return src;
    final k = maxSide / longest;
    final w = math.max(1, (src.width * k).round());
    final h = math.max(1, (src.height * k).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..isAntiAlias = true,
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(w, h);
    picture.dispose();
    return out;
  }

  static Future<ui.Image> _fromPixels(Uint8List pixels, int w, int h) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, w, h, ui.PixelFormat.rgba8888, completer.complete);
    return completer.future;
  }

  /// يطبّق المنحنيات ويعيد صورة جديدة (على المستدعي استدعاء dispose لها).
  static Future<ui.Image?> process(ui.Image src, ScheduleBackgroundCurves curves, int maxSide) async {
    final fitted = await _fit(src, maxSide);
    try {
      final data = await fitted.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final input = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final out = await compute<_LutJob, Uint8List>(
        _applyLuts,
        _LutJob(input, curves.lutFor(1), curves.lutFor(2), curves.lutFor(3)),
      );
      return await _fromPixels(out, fitted.width, fitted.height);
    } finally {
      if (!identical(fitted, src)) fitted.dispose();
    }
  }

  /// نسخة PNG للحفظ النهائي.
  static Future<Uint8List?> bakePng(ui.Image src, ScheduleBackgroundCurves curves) async {
    final image = await process(src, curves, maxBakeSide);
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }
}
