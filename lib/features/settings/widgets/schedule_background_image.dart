// ============================================================================
// FILE: lib/features/settings/widgets/schedule_background_image.dart
// Description: نموذج تعديل خلفية الجدول + المكوّن الذي يرسمها.
// يُستخدم نفس المكوّن في شاشة التعديل وفي المصغّر وفي الجدول، فيتطابق ما تراه.
// الصورة الأصلية لا تُعدَّل أبدًا؛ القص والتدوير والألوان والضبابية تُطبَّق
// وقت الرسم، وحدها المنحنيات تُخبَز في ملف PNG مستقل عند الحفظ.
// ============================================================================

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

enum ScheduleBlurMode { off, full, linear, radial }

// ───────────────────────────── المنحنيات ─────────────────────────────

/// منحنيات الألوان: 4 قنوات [RGB, R, G, B] × 5 نقاط عند x = 0 / .25 / .5 / .75 / 1.
@immutable
class ScheduleBackgroundCurves {
  const ScheduleBackgroundCurves(this.points);

  static const List<double> _base = [0, .25, .5, .75, 1];
  static const ScheduleBackgroundCurves identity =
      ScheduleBackgroundCurves([_base, _base, _base, _base]);

  final List<List<double>> points;

  bool get isIdentity => isCloseTo(identity);

  bool isCloseTo(ScheduleBackgroundCurves other) {
    for (var c = 0; c < 4; c++) {
      for (var i = 0; i < 5; i++) {
        if ((points[c][i] - other.points[c][i]).abs() > .004) return false;
      }
    }
    return true;
  }

  ScheduleBackgroundCurves withPoint(int channel, int index, double y) {
    final next = [for (final ch in points) List<double>.of(ch)];
    next[channel][index] = y.clamp(0.0, 1.0).toDouble();
    return ScheduleBackgroundCurves(next);
  }

  static List<double> _slopes(List<double> y) {
    const double h = .25;
    final d = [for (var i = 0; i < 4; i++) (y[i + 1] - y[i]) / h];
    final m = List<double>.filled(5, 0);
    m[0] = d[0];
    m[4] = d[3];
    for (var i = 1; i < 4; i++) {
      m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
    }
    for (var i = 0; i < 4; i++) {
      if (d[i] == 0) {
        m[i] = 0;
        m[i + 1] = 0;
        continue;
      }
      final a = m[i] / d[i];
      final b = m[i + 1] / d[i];
      final s = a * a + b * b;
      if (s > 9) {
        final t = 3 / math.sqrt(s);
        m[i] = t * a * d[i];
        m[i + 1] = t * b * d[i];
      }
    }
    return m;
  }

  /// قيمة المنحنى (استيفاء Hermite أحادي الاتجاه) عند x في 0..1.
  double evaluate(int channel, double x) {
    final y = points[channel];
    final m = _slopes(y);
    final xc = x.clamp(0.0, 1.0).toDouble();
    final i = math.min((xc / .25).floor(), 3);
    final t = (xc - i * .25) / .25;
    final t2 = t * t;
    final t3 = t2 * t;
    final v = (2 * t3 - 3 * t2 + 1) * y[i] +
        (t3 - 2 * t2 + t) * .25 * m[i] +
        (-2 * t3 + 3 * t2) * y[i + 1] +
        (t3 - t2) * .25 * m[i + 1];
    return v.clamp(0.0, 1.0).toDouble();
  }

  /// جدول 256 قيمة لقناة لون (1=R, 2=G, 3=B) مع دمج منحنى RGB العام.
  Uint8List lutFor(int colorChannel) {
    final out = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      final a = evaluate(colorChannel, i / 255);
      out[i] = (evaluate(0, a) * 255).round().clamp(0, 255).toInt();
    }
    return out;
  }
}

// ───────────────────────────── نموذج التعديل ─────────────────────────────

/// موضع الصورة بعد حساب القص/التدوير لحجم إطار معيّن.
class ScheduleBackgroundLayout {
  const ScheduleBackgroundLayout({
    required this.scale,
    required this.offset,
    required this.rangeX,
    required this.rangeY,
    required this.cosA,
    required this.sinA,
    required this.matrix,
    required this.layerWidth,
    required this.layerHeight,
  });

  final double scale;
  final Offset offset;
  final double rangeX;
  final double rangeY;
  final double cosA;
  final double sinA;
  final Matrix4 matrix;
  final double layerWidth;
  final double layerHeight;
}

@immutable
class ScheduleBackgroundEdit {
  const ScheduleBackgroundEdit({
    this.srcWidth = 0,
    this.srcHeight = 0,
    this.quarterTurns = 0,
    this.flipH = false,
    this.angle = 0,
    this.zoom = 1,
    this.nx = 0,
    this.ny = 0,
    this.enhance = 0,
    this.exposure = 0,
    this.contrast = 0,
    this.warmth = 0,
    this.saturation = 0,
    this.fade = 0,
    this.blurMode = ScheduleBlurMode.off,
    this.blurAmount = .5,
    this.blurCx = .5,
    this.blurCy = .5,
    this.blurRadius = .3,
    this.blurAngle = 0,
    this.curves = ScheduleBackgroundCurves.identity,
  });

  static const double maxZoom = 8;
  static const double maxAngle = 45;

  // أبعاد الصورة الأصلية بالبكسل (بعد تطبيق اتجاه EXIF).
  final int srcWidth;
  final int srcHeight;

  // الهندسة
  final int quarterTurns; // 0..3 (×90°)
  final bool flipH;
  final double angle; // درجات، -45..45
  final double zoom; // ≥ 1 نسبةً لأقل تكبير يغطي الشاشة
  final double nx; // -1..1 موضع الصورة داخل الهامش المتاح
  final double ny;

  // الألوان
  final double enhance; // 0..1
  final double exposure; // -1..1
  final double contrast; // -1..1
  final double warmth; // -1..1
  final double saturation; // -1..1
  final double fade; // 0..0.85 مزج مع لون الخلفية

  // الضبابية
  final ScheduleBlurMode blurMode;
  final double blurAmount; // 0..1
  final double blurCx; // 0..1
  final double blurCy; // 0..1
  final double blurRadius; // نسبة من أقصر ضلع
  final double blurAngle; // راديان (للطولي)

  final ScheduleBackgroundCurves curves;

  ScheduleBackgroundEdit copyWith({
    int? srcWidth,
    int? srcHeight,
    int? quarterTurns,
    bool? flipH,
    double? angle,
    double? zoom,
    double? nx,
    double? ny,
    double? enhance,
    double? exposure,
    double? contrast,
    double? warmth,
    double? saturation,
    double? fade,
    ScheduleBlurMode? blurMode,
    double? blurAmount,
    double? blurCx,
    double? blurCy,
    double? blurRadius,
    double? blurAngle,
    ScheduleBackgroundCurves? curves,
  }) =>
      ScheduleBackgroundEdit(
        srcWidth: srcWidth ?? this.srcWidth,
        srcHeight: srcHeight ?? this.srcHeight,
        quarterTurns: quarterTurns ?? this.quarterTurns,
        flipH: flipH ?? this.flipH,
        angle: angle ?? this.angle,
        zoom: zoom ?? this.zoom,
        nx: nx ?? this.nx,
        ny: ny ?? this.ny,
        enhance: enhance ?? this.enhance,
        exposure: exposure ?? this.exposure,
        contrast: contrast ?? this.contrast,
        warmth: warmth ?? this.warmth,
        saturation: saturation ?? this.saturation,
        fade: fade ?? this.fade,
        blurMode: blurMode ?? this.blurMode,
        blurAmount: blurAmount ?? this.blurAmount,
        blurCx: blurCx ?? this.blurCx,
        blurCy: blurCy ?? this.blurCy,
        blurRadius: blurRadius ?? this.blurRadius,
        blurAngle: blurAngle ?? this.blurAngle,
        curves: curves ?? this.curves,
      );

  // ───────── التخزين ─────────

  static double _r(double v) => (v * 1000).round() / 1000;

  Map<String, dynamic> toJson() => {
        'w': srcWidth,
        'h': srcHeight,
        'q': quarterTurns,
        'f': flipH,
        'a': _r(angle),
        'z': _r(zoom),
        'x': _r(nx),
        'y': _r(ny),
        'en': _r(enhance),
        'ex': _r(exposure),
        'co': _r(contrast),
        'wa': _r(warmth),
        'sa': _r(saturation),
        'fa': _r(fade),
        'bm': blurMode.index,
        'ba': _r(blurAmount),
        'bx': _r(blurCx),
        'by': _r(blurCy),
        'br': _r(blurRadius),
        'bg': _r(blurAngle),
        'cv': [
          for (final c in curves.points) [for (final v in c) _r(v)],
        ],
      };

  factory ScheduleBackgroundEdit.fromJson(Map<String, dynamic> j) {
    double d(String k, double def, double lo, double hi) =>
        (j[k] is num) ? (j[k] as num).toDouble().clamp(lo, hi).toDouble() : def;
    int i(String k, int def) => (j[k] is num) ? (j[k] as num).toInt() : def;

    var curves = ScheduleBackgroundCurves.identity;
    final raw = j['cv'];
    if (raw is List && raw.length == 4) {
      try {
        final parsed = [
          for (final c in raw)
            [for (final v in (c as List)) (v as num).toDouble().clamp(0.0, 1.0).toDouble()],
        ];
        if (parsed.every((c) => c.length == 5)) curves = ScheduleBackgroundCurves(parsed);
      } catch (_) {}
    }

    return ScheduleBackgroundEdit(
      srcWidth: i('w', 0),
      srcHeight: i('h', 0),
      quarterTurns: i('q', 0).clamp(0, 3).toInt(),
      flipH: j['f'] == true,
      angle: d('a', 0, -maxAngle, maxAngle),
      zoom: d('z', 1, 1, maxZoom),
      nx: d('x', 0, -1, 1),
      ny: d('y', 0, -1, 1),
      enhance: d('en', 0, 0, 1),
      exposure: d('ex', 0, -1, 1),
      contrast: d('co', 0, -1, 1),
      warmth: d('wa', 0, -1, 1),
      saturation: d('sa', 0, -1, 1),
      fade: d('fa', 0, 0, .85),
      blurMode: ScheduleBlurMode.values[i('bm', 0).clamp(0, 3).toInt()],
      blurAmount: d('ba', .5, 0, 1),
      blurCx: d('bx', .5, 0, 1),
      blurCy: d('by', .5, 0, 1),
      blurRadius: d('br', .3, .08, 1.2),
      blurAngle: d('bg', 0, -10, 10),
      curves: curves,
    );
  }

  bool sameAs(ScheduleBackgroundEdit other) =>
      jsonEncode(toJson()) == jsonEncode(other.toJson());

  // ───────── الهندسة ─────────

  /// يحسب موضع الصورة داخل إطار بحجم [v]. null إن كانت أبعاد الصورة مجهولة.
  ScheduleBackgroundLayout? layout(Size v) {
    if (srcWidth <= 0 || srcHeight <= 0 || v.isEmpty) return null;
    final odd = quarterTurns.isOdd;
    final cw = (odd ? srcHeight : srcWidth).toDouble();
    final ch = (odd ? srcWidth : srcHeight).toDouble();

    final th = angle * math.pi / 180;
    final c = math.cos(th);
    final s = math.sin(th);

    // نصف امتداد الإطار بعد تدويره إلى إحداثيات الصورة.
    final maxX = v.width / 2 * c.abs() + v.height / 2 * s.abs();
    final maxY = v.width / 2 * s.abs() + v.height / 2 * c.abs();

    // أقل تكبير يجعل الصورة تغطي الإطار بالكامل مهما كانت زاوية الدوران.
    final minScale = math.max(maxX * 2 / cw, maxY * 2 / ch);
    final z = zoom.clamp(1.0, maxZoom).toDouble();
    final scale = minScale * z;

    final rangeX = math.max(0.0, cw * scale / 2 - maxX);
    final rangeY = math.max(0.0, ch * scale / 2 - maxY);
    final ux = nx.clamp(-1.0, 1.0) * rangeX;
    final uy = ny.clamp(-1.0, 1.0) * rangeY;
    final ox = ux * c - uy * s;
    final oy = ux * s + uy * c;

    final w = srcWidth * scale;
    final h = srcHeight * scale;
    final phi = quarterTurns * math.pi / 2 + th;

    final matrix = Matrix4.translationValues(v.width / 2 + ox, v.height / 2 + oy, 0) *
        Matrix4.rotationZ(phi) *
        Matrix4.diagonal3Values(flipH ? -1 : 1, 1, 1) *
        Matrix4.translationValues(-w / 2, -h / 2, 0);

    return ScheduleBackgroundLayout(
      scale: scale,
      offset: Offset(ox, oy),
      rangeX: rangeX,
      rangeY: rangeY,
      cosA: c,
      sinA: s,
      matrix: matrix,
      layerWidth: w,
      layerHeight: h,
    );
  }

  /// تحريك + تكبير حول نقطة [focal] (نسبةً لمركز الإطار).
  ScheduleBackgroundEdit withGesture(
    Size v, {
    required Offset focal,
    double zoomFactor = 1,
    Offset pan = Offset.zero,
  }) {
    final l = layout(v);
    if (l == null) return this;
    final newZoom = (zoom * zoomFactor).clamp(1.0, maxZoom).toDouble();
    final real = newZoom / zoom;
    final newOffset = focal - (focal - l.offset) * real + pan;
    final l2 = copyWith(zoom: newZoom).layout(v)!;
    // إلى إحداثيات الصورة: R(-θ)·o
    final ux = newOffset.dx * l2.cosA + newOffset.dy * l2.sinA;
    final uy = -newOffset.dx * l2.sinA + newOffset.dy * l2.cosA;
    return copyWith(
      zoom: newZoom,
      nx: l2.rangeX > 1e-6 ? (ux / l2.rangeX).clamp(-1.0, 1.0).toDouble() : 0,
      ny: l2.rangeY > 1e-6 ? (uy / l2.rangeY).clamp(-1.0, 1.0).toDouble() : 0,
    );
  }

  // ───────── الألوان ─────────

  bool get hasColorAdjust =>
      enhance.abs() > .001 ||
      exposure.abs() > .001 ||
      contrast.abs() > .001 ||
      warmth.abs() > .001 ||
      saturation.abs() > .001;

  /// مصفوفة ColorFilter (٢٠ قيمة) أو null إن لم يوجد تعديل.
  List<double>? get colorMatrix {
    if (!hasColorAdjust) return null;
    var m = <double>[1, 0, 0, 0, 1, 0, 0, 0, 1];
    var b = <double>[0, 0, 0];

    // يطبّق تحويلًا جديدًا بعد التحويلات السابقة.
    void apply(List<double> n, List<double> nb) {
      final r = List<double>.filled(9, 0);
      for (var i = 0; i < 3; i++) {
        for (var j = 0; j < 3; j++) {
          var sum = 0.0;
          for (var k = 0; k < 3; k++) {
            sum += n[i * 3 + k] * m[k * 3 + j];
          }
          r[i * 3 + j] = sum;
        }
      }
      final rb = List<double>.filled(3, 0);
      for (var i = 0; i < 3; i++) {
        var sum = nb[i];
        for (var k = 0; k < 3; k++) {
          sum += n[i * 3 + k] * b[k];
        }
        rb[i] = sum;
      }
      m = r;
      b = rb;
    }

    final g = math.pow(2, exposure * .8).toDouble();
    apply([g, 0, 0, 0, g, 0, 0, 0, g], [0, 0, 0]);

    final w = warmth * .12;
    apply([1 + w, 0, 0, 0, 1 + w * .15, 0, 0, 0, 1 - w], [0, 0, 0]);

    final sat = ((1 + saturation) * (1 + enhance * .3)).clamp(0.0, 3.0).toDouble();
    const lr = .2126;
    const lg = .7152;
    const lb = .0722;
    apply([
      lr * (1 - sat) + sat, lg * (1 - sat), lb * (1 - sat),
      lr * (1 - sat), lg * (1 - sat) + sat, lb * (1 - sat),
      lr * (1 - sat), lg * (1 - sat), lb * (1 - sat) + sat,
    ], [0, 0, 0]);

    final k = ((1 + contrast * .6) * (1 + enhance * .2)).clamp(.2, 2.5).toDouble();
    final off = .5 * (1 - k);
    apply([k, 0, 0, 0, k, 0, 0, 0, k], [off, off, off]);

    return [
      m[0], m[1], m[2], 0, b[0] * 255,
      m[3], m[4], m[5], 0, b[1] * 255,
      m[6], m[7], m[8], 0, b[2] * 255,
      0, 0, 0, 1, 0,
    ];
  }
}

// ───────────────────────────── الرسم ─────────────────────────────

/// خلفية الجدول: تُستخدم في الجدول وفي المصغّرات وفي شاشة التعديل.
class ScheduleBackgroundImage extends StatelessWidget {
  const ScheduleBackgroundImage({
    super.key,
    required this.path,
    required this.veilColor,
    required this.edit,
    this.overrideImage,
  });

  /// الصورة المعروضة (الأصلية، أو نسخة المنحنيات المخبوزة).
  final String path;

  /// لون خلفية التطبيق، يُمزج مع الصورة عند "التخفيف".
  final Color veilColor;
  final ScheduleBackgroundEdit edit;

  /// معاينة منحنيات حيّة داخل شاشة التعديل فقط.
  final ui.Image? overrideImage;

  Widget _bitmap(BoxFit fit) => overrideImage != null
      ? RawImage(image: overrideImage, fit: fit, filterQuality: FilterQuality.high)
      : Image.file(
          File(path),
          key: ValueKey(path),
          fit: fit,
          // low (الافتراضي) يشوّش صور 4K عند تصغيرها؛ high يحافظ على التفاصيل.
          filterQuality: FilterQuality.high,
          isAntiAlias: true,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        );

  Widget _layer(Size size) {
    final l = edit.layout(size);
    // صور قديمة بلا أبعاد محفوظة: عرض عادي بوضع cover.
    if (l == null) return SizedBox.expand(child: _bitmap(BoxFit.cover));
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: l.layerWidth,
            height: l.layerHeight,
            child: Transform(
              // بدون filterQuality حتى تُرسم الصورة مباشرة بأعلى جودة.
              transform: l.matrix,
              child: _bitmap(BoxFit.fill),
            ),
          ),
        ],
      ),
    );
  }

  ui.Shader _mask(Rect b) {
    const opaque = Colors.black;
    const clear = Colors.transparent;
    final c = Offset(edit.blurCx * b.width, edit.blurCy * b.height);
    if (edit.blurMode == ScheduleBlurMode.radial) {
      final outer = edit.blurRadius * b.shortestSide;
      return ui.Gradient.radial(c, outer, [opaque, opaque, clear], [0, .55, 1]);
    }
    final half = edit.blurRadius * b.shortestSide * 1.2;
    final n = Offset(-math.sin(edit.blurAngle), math.cos(edit.blurAngle));
    return ui.Gradient.linear(c - n * half, c + n * half, [clear, opaque, opaque, clear], [0, .25, .75, 1]);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final sigma = edit.blurAmount * 22 * (size.width / 400);
          final blur = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp);

          Widget base;
          switch (edit.blurMode) {
            case ScheduleBlurMode.off:
              base = _layer(size);
            case ScheduleBlurMode.full:
              base = ImageFiltered(imageFilter: blur, child: _layer(size));
            case ScheduleBlurMode.linear:
            case ScheduleBlurMode.radial:
              base = Stack(
                fit: StackFit.expand,
                children: [
                  ImageFiltered(imageFilter: blur, child: _layer(size)),
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: _mask,
                    child: _layer(size),
                  ),
                ],
              );
          }

          final matrix = edit.colorMatrix;
          if (matrix != null) {
            base = ColorFiltered(colorFilter: ColorFilter.matrix(matrix), child: base);
          }

          return ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                base,
                if (edit.fade > .001)
                  IgnorePointer(
                    child: ColoredBox(color: veilColor.withValues(alpha: edit.fade.clamp(0.0, 1.0))),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
