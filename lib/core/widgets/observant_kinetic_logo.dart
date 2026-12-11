import 'dart:math' as math;
import 'package:flutter/material.dart';

/// حلقة ملتزم مع الكتلة السفلية المأخوذة من مسار SVG الأصلي نفسه.
/// الامتداد والكتلة السفلية يرسمان كمسار واحد، ولا تُضاف بينهما وصلة منفصلة.
class ObservantKineticLogo extends StatelessWidget {
  const ObservantKineticLogo({
    super.key,
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  static const double aspectRatio = 113.4 / 146.2;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: CustomPaint(
        painter: _ObservantKineticLogoPainter(
          progress: progress.clamp(0.0, 1.0).toDouble(),
          color: color,
        ),
      ),
    );
  }
}

/// يعيد الحركة باستمرار داخل التبويب، ويحترم إعداد تقليل الحركة في النظام.
class ObservantKineticLogoLoop extends StatefulWidget {
  const ObservantKineticLogoLoop({
    super.key,
    required this.color,
  });

  final Color color;

  @override
  State<ObservantKineticLogoLoop> createState() =>
      _ObservantKineticLogoLoopState();
}

class _ObservantKineticLogoLoopState extends State<ObservantKineticLogoLoop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotionPreference();
  }

  void _syncMotionPreference() {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => ObservantKineticLogo(
        progress: _controller.value,
        color: widget.color,
      ),
    );
  }
}

class _ObservantKineticLogoPainter extends CustomPainter {
  const _ObservantKineticLogoPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  // أبعاد مسار SVG الأصلي، وتُعامل وحداته هنا كسنتيمترات للمحاكاة.
  static const double _outerRadius = 52.66;
  static const double _innerRadius = 37.55;
  static const double _attachmentRadius = 49.48;
  // نفس حدود viewBox في SVG: -56.7 -56.7 113.4 146.2.
  static const double _viewWidth = 113.4;
  static const double _viewHeight = 146.2;
  static const double _viewCenterX = 56.7;
  static const double _viewCenterY = 56.7;
  static const int _ringSamples = 420;
  static const int _lobeSamplesCount = 300;

  // السرعة الابتدائية لمركز كتلة الامتداد والكرة كوحدة واحدة: 15 سم/ث.
  static const double _initialTangentialSpeed = 15.0;

  // دورة كاملة مدتها 3 ثوانٍ: نصف قوس متسارع، انفصال، سقوط حر، التقاط،
  // ثم عودة قصيرة إلى وضع البداية بسرعة ابتدائية مطابقة لسرعة الحلقة التالية.
  static const double _cycleDuration = 3.0;
  static const double _orbitDuration = 2.08;
  static const double _tearDuration = 0.12;
  static const double _flightDuration = 0.52;
  static const double _catchDuration = 0.20;
  static const double _finishDuration = 0.08;

  static const double _gravityCmPerSecondSquared = 980.0;
  static const double _horizontalDragTime = 0.055;
  static const double _spinDragTime = 0.11;

  static final double _angularAcceleration =
      2.0 * (math.pi - _initialOmega * _orbitDuration) /
          (_orbitDuration * _orbitDuration);
  static final double _topOmega =
      _initialOmega + _angularAcceleration * _orbitDuration;

  static final Path _sourceLobePath = _originalLobePath();
  static final List<Offset> _sourceLobeSamples = _sampleSourceLobe();
  static final Offset _sourceLobeCenter =
      _polygonCentroid(_sourceLobeSamples);
  static final double _massOrbitRadius = _sourceLobeCenter.distance;
  static final double _initialOmega =
      _initialTangentialSpeed / _massOrbitRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final scale = math.min(
      size.width / _viewWidth,
      size.height / _viewHeight,
    ).toDouble();
    canvas.save();
    canvas.translate(
      size.width * (_viewCenterX / _viewWidth),
      size.height * (_viewCenterY / _viewHeight),
    );
    canvas.scale(scale);

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final seconds = progress.clamp(0.0, 1.0).toDouble() * _cycleDuration;
    final orbitEnd = _orbitDuration;
    final tearEnd = orbitEnd + _tearDuration;
    final flightEnd = tearEnd + _flightDuration;
    final catchEnd = flightEnd + _catchDuration;

    if (seconds <= orbitEnd) {
      _paintAttachedOrbit(canvas, fill, seconds);
    } else if (seconds <= tearEnd) {
      _paintTear(canvas, fill, (seconds - orbitEnd) / _tearDuration);
    } else if (seconds <= flightEnd) {
      _paintFlight(canvas, fill, (seconds - tearEnd) / _flightDuration);
    } else if (seconds <= catchEnd) {
      _paintCatch(canvas, fill, (seconds - flightEnd) / _catchDuration);
    } else {
      _paintFinish(canvas, fill, (seconds - catchEnd) / _finishDuration);
    }

    canvas.restore();
  }

  void _paintAttachedOrbit(Canvas canvas, Paint fill, double seconds) {
    final t = seconds.clamp(0.0, _orbitDuration).toDouble();
    final angle = math.pi / 2 +
        _initialOmega * t +
        0.5 * _angularAcceleration * t * t;
    final omega = _initialOmega + _angularAcceleration * t;
    final speed = omega * _massOrbitRadius;
    final speedRatio = _clamp01(
      (speed - _initialTangentialSpeed) /
          (_topOmega * _massOrbitRadius - _initialTangentialSpeed),
    );

    // تموج ينتقل خلف نقطة الالتصاق: ضغط أمام الكتلة وارتداد مرن خلفها.
    final wavePhase = t * (4.8 + 1.6 * speedRatio);
    final ring = _ringPath(
      contactAngle: angle,
      deformation: 1.65 * speedRatio,
      wavePhase: wavePhase,
      impulse: 0.0,
    );
    final lobe = _lobePath(
      angle: angle,
      tension: 0.92 * speedRatio,
      wavePhase: wavePhase,
    );
    _drawUnion(canvas, fill, ring, lobe);
  }

  void _paintTear(Canvas canvas, Paint fill, double raw) {
    final q = _easeInOutCubic(raw);
    final angle = 3 * math.pi / 2;
    final tension = 0.92 + 0.08 * q;
    final ring = _ringPath(
      contactAngle: angle,
      deformation: 1.65 + (1.10 - 1.65) * q,
      wavePhase: 13.312 + (15.0 - 13.312) * q,
      impulse: 2.25 * q,
    );
    final lobe = _lobePath(
      angle: angle,
      tension: tension,
      wavePhase: 13.312 + (15.0 - 13.312) * q,
    );

    // حتى لحظة القطع يظل الامتداد والكرة مساراً واحداً ملتحماً بالحلقة.
    if (q < 0.999) {
      _drawUnion(canvas, fill, ring, lobe);
    } else {
      canvas.drawPath(ring, fill);
      canvas.drawPath(lobe, fill);
    }
  }

  void _paintFlight(Canvas canvas, Paint fill, double raw) {
    final q = _clamp01(raw);
    final elapsed = q * _flightDuration;
    final releaseAngle = 3 * math.pi / 2;
    final releaseRotation = releaseAngle - math.pi / 2;
    final releaseTension = 1.0;
    final releasePoints = _lobePoints(
      angle: releaseAngle,
      tension: releaseTension,
      wavePhase: 15.0,
    );
    final startCenter = _rotatePoint(_sourceLobeCenter, releaseRotation);

    // مركبة المماس تحفظ قصور الحركة عند الانفصال، ومقاومة الهواء تخمدها تدريجياً.
    final horizontalTravel = _topOmega * _massOrbitRadius *
        _horizontalDragTime *
        (1 - math.exp(-elapsed / _horizontalDragTime));
    final endCenter = Offset(
      startCenter.dx + _topOmega * _massOrbitRadius *
          _horizontalDragTime *
          (1 - math.exp(-_flightDuration / _horizontalDragTime)),
      _sourceLobeCenter.dy,
    );
    final initialVerticalVelocity =
        (endCenter.dy - startCenter.dy -
                0.5 * _gravityCmPerSecondSquared *
                    _flightDuration * _flightDuration) /
            _flightDuration;
    final center = Offset(
      startCenter.dx + horizontalTravel,
      startCenter.dy + initialVerticalVelocity * elapsed +
          0.5 * _gravityCmPerSecondSquared * elapsed * elapsed,
    );
    final spin = _topOmega * _spinDragTime *
        (1 - math.exp(-elapsed / _spinDragTime));
    final relaxation = _smoothstep(q);
    final points = _moveLobePoints(
      releasePoints,
      fromCenter: startCenter,
      toCenter: center,
      rotation: spin,
      relaxation: relaxation,
    );
    final mass = _closedSmoothPath(points);

    // موجة الانفصال تنتشر في الحلقة ثم تخمد، فيما تتحرك الكتلة الحرة كوحدة واحدة.
    final ring = _ringPath(
      contactAngle: releaseAngle,
      deformation: 1.10 * math.exp(-elapsed * 2.8),
      wavePhase: 15.0 + elapsed * 13.0,
      impulse: 2.25 * math.exp(-elapsed * 3.8),
    );
    canvas.drawPath(ring, fill);
    canvas.drawPath(mass, fill);
  }

  void _paintCatch(Canvas canvas, Paint fill, double raw) {
    final q = _clamp01(raw);
    final blend = _clamp01(
      _smoothstep(q) + 0.045 * math.exp(-6.0 * q) * math.sin(13.0 * q),
    );
    final releaseAngle = 3 * math.pi / 2;
    final releaseRotation = releaseAngle - math.pi / 2;
    final releasePoints = _lobePoints(
      angle: releaseAngle,
      tension: 1.0,
      wavePhase: 15.0,
    );
    final startCenter = _rotatePoint(_sourceLobeCenter, releaseRotation);
    final horizontalTravel = _topOmega * _massOrbitRadius *
        _horizontalDragTime *
        (1 - math.exp(-_flightDuration / _horizontalDragTime));
    final flightCenter = Offset(
      startCenter.dx + horizontalTravel,
      _sourceLobeCenter.dy,
    );
    final spin = _topOmega * _spinDragTime *
        (1 - math.exp(-_flightDuration / _spinDragTime));
    final freePoints = _moveLobePoints(
      releasePoints,
      fromCenter: startCenter,
      toCenter: flightCenter,
      rotation: spin,
      relaxation: 1.0,
    );

    // يلتقطها الطرف المقابل مع انضغاط ثم ارتداد قصير للموضع والاتجاه.
    final attachedAngle = math.pi / 2 -
        _initialOmega * (_finishDuration + _catchDuration * (1 - q));
    final attachedPoints = _lobePoints(
      angle: attachedAngle,
      tension: 0.0,
      wavePhase: 22.0,
    );
    final points = _lerpPointLists(freePoints, attachedPoints, blend);
    final ring = _ringPath(
      contactAngle: 3 * math.pi / 2 +
          (math.pi / 2 - 3 * math.pi / 2) * _smoothstep(q),
      deformation: 0.257 * (1 - _smoothstep(q)) +
          0.78 * math.sin(math.pi * q) * math.exp(-q * 0.5),
      wavePhase: 21.76 + q * 8.0,
      impulse: 2.25 * math.exp(-_flightDuration * 3.8) * (1 - q) +
          0.65 * math.sin(math.pi * q),
    );
    final mass = _closedSmoothPath(points);
    _drawUnion(canvas, fill, ring, mass);
  }

  void _paintFinish(Canvas canvas, Paint fill, double raw) {
    final q = _clamp01(raw);
    // آخر جزء من الالتقاط يتصل حركياً بأول جزء: الموضع والسرعة 15 سم/ث.
    final angle = math.pi / 2 - _initialOmega * _finishDuration +
        _initialOmega * _finishDuration * q;
    final ring = _ringPath(
      contactAngle: angle,
      deformation: 0.0,
      wavePhase: 31.0 + q * 2.0,
      impulse: 0.0,
    );
    final lobe = _lobePath(
      angle: angle,
      tension: 0.0,
      wavePhase: 31.0 + q * 2.0,
    );
    _drawUnion(canvas, fill, ring, lobe);
  }

  Path _lobePath({
    required double angle,
    required double tension,
    required double wavePhase,
  }) {
    return _closedSmoothPath(
      _lobePoints(
        angle: angle,
        tension: tension,
        wavePhase: wavePhase,
      ),
    );
  }

  List<Offset> _lobePoints({
    required double angle,
    required double tension,
    required double wavePhase,
  }) {
    final phi = angle - math.pi / 2;
    final cosine = math.cos(phi);
    final sine = math.sin(phi);
    final amount = _clamp01(tension);

    return _sourceLobeSamples.map((source) {
      final depth = math.max(0.0, source.dy - _attachmentRadius).toDouble();
      final neckWindow = math.exp(
        -math.pow((depth - 11.5) / 5.2, 2).toDouble(),
      );
      final extensionWeight = _smoothstep(depth / 35.0);
      final contactWeight = _smoothstep(depth / 5.0);
      final elasticWave =
          math.sin(wavePhase - depth * 0.27) * math.exp(-depth / 42.0);
      final lateral = source.dx * (1 - 0.20 * amount * neckWindow) +
          0.48 * amount * contactWeight * elasticWave;
      final radial = _attachmentRadius +
          (source.dy - _attachmentRadius) *
              (1 + 0.095 * amount * extensionWeight) +
          0.34 * amount * contactWeight * elasticWave;
      return Offset(
        cosine * lateral - sine * radial,
        sine * lateral + cosine * radial,
      );
    }).toList(growable: false);
  }

  List<Offset> _moveLobePoints(
    List<Offset> sourcePoints, {
    required Offset fromCenter,
    required Offset toCenter,
    required double rotation,
    required double relaxation,
  }) {
    final c = math.cos(rotation);
    final s = math.sin(rotation);
    return sourcePoints.map((point) {
      final relative = point - fromCenter;
      final rotated = Offset(
        c * relative.dx - s * relative.dy,
        s * relative.dx + c * relative.dy,
      );
      final freePoint = toCenter + rotated;
      // يخفّ أثر الاستطالة في الهواء قبل أن تستعيد الكتلة شكلها عند الالتقاط.
      final contracted = toCenter + rotated * (1 - 0.035 * relaxation);
      return Offset.lerp(freePoint, contracted, relaxation) ?? freePoint;
    }).toList(growable: false);
  }

  List<Offset> _lerpPointLists(
    List<Offset> from,
    List<Offset> to,
    double amount,
  ) {
    final q = _clamp01(amount);
    final count = from.length < to.length ? from.length : to.length;
    return List<Offset>.generate(
      count,
      (index) => Offset.lerp(from[index], to[index], q) ?? from[index],
      growable: false,
    );
  }

  Path _ringPath({
    required double contactAngle,
    required double deformation,
    required double wavePhase,
    required double impulse,
  }) {
    final outer = <Offset>[];
    final inner = <Offset>[];
    for (var i = 0; i < _ringSamples; i++) {
      final angle = 2 * math.pi * i / _ringSamples;
      final outerRadius = _deformedRadius(
        base: _outerRadius,
        angle: angle,
        contactAngle: contactAngle,
        deformation: deformation,
        wavePhase: wavePhase,
        impulse: impulse,
        outer: true,
      );
      final innerRadius = _deformedRadius(
        base: _innerRadius,
        angle: angle,
        contactAngle: contactAngle,
        deformation: deformation,
        wavePhase: wavePhase,
        impulse: impulse,
        outer: false,
      );
      outer.add(_polar(outerRadius, angle));
      inner.add(_polar(innerRadius, angle));
    }

    return Path()
      ..fillType = PathFillType.evenOdd
      ..addPath(_closedSmoothPath(outer), Offset.zero)
      ..addPath(_closedSmoothPath(inner), Offset.zero);
  }

  double _deformedRadius({
    required double base,
    required double angle,
    required double contactAngle,
    required double deformation,
    required double wavePhase,
    required double impulse,
    required bool outer,
  }) {
    final delta = _wrapAngle(angle - contactAngle);
    final contact = math.exp(-math.pow(delta / 0.17, 2).toDouble());
    final leading = math.exp(
      -math.pow((delta - 0.25) / 0.23, 2).toDouble(),
    );
    final trailing = math.exp(
      -math.pow((delta + 0.30) / 0.38, 2).toDouble(),
    );
    final wake = math.exp(-delta.abs() / 0.92) *
        math.sin(delta * 8.2 - wavePhase);
    final impactWave = math.exp(-math.pow((delta + 0.42) / 0.48, 2).toDouble()) *
        math.sin(wavePhase * 0.72 + delta * 4.6);

    if (outer) {
      return base + deformation *
              (0.92 * contact + 0.34 * leading - 0.52 * trailing +
                  0.24 * wake) +
          impulse * 0.68 * impactWave;
    }
    return base - deformation *
            (0.40 * contact + 0.11 * leading - 0.16 * trailing +
                0.10 * wake) -
        impulse * 0.20 * impactWave;
  }

  Path _closedSmoothPath(List<Offset> points) {
    if (points.length < 4) return Path();
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    final count = points.length;
    for (var i = 0; i < count; i++) {
      final p0 = points[(i - 1 + count) % count];
      final p1 = points[i];
      final p2 = points[(i + 1) % count];
      final p3 = points[(i + 2) % count];
      final c1 = p1 + (p2 - p0) * (1 / 6);
      final c2 = p2 - (p3 - p1) * (1 / 6);
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path..close();
  }

  void _drawUnion(Canvas canvas, Paint fill, Path ring, Path mass) {
    try {
      final united = Path.combine(PathOperation.union, ring, mass);
      canvas.drawPath(united, fill);
    } on Object {
      // احتياط للمنصات التي قد ترفض عملية Boolean على مسارات معقدة.
      canvas.drawPath(ring, fill);
      canvas.drawPath(mass, fill);
    }
  }

  Offset _polar(double radius, double angle) =>
      Offset(math.cos(angle) * radius, math.sin(angle) * radius);

  Offset _rotatePoint(Offset point, double angle) {
    final c = math.cos(angle);
    final s = math.sin(angle);
    return Offset(
      c * point.dx - s * point.dy,
      s * point.dx + c * point.dy,
    );
  }

  double _easeInOutCubic(double value) {
    final t = _clamp01(value);
    return t < 0.5
        ? 4 * t * t * t
        : (1 - math.pow(-2 * t + 2, 3) / 2).toDouble();
  }

  double _smoothstep(double value) {
    final t = _clamp01(value);
    return t * t * (3 - 2 * t);
  }

  double _clamp01(double value) => value.clamp(0.0, 1.0).toDouble();

  double _wrapAngle(double value) {
    var angle = value;
    while (angle > math.pi) {
      angle -= 2 * math.pi;
    }
    while (angle < -math.pi) {
      angle += 2 * math.pi;
    }
    return angle;
  }

  static Offset _polygonCentroid(List<Offset> points) {
    if (points.length < 3) return Offset.zero;
    var twiceArea = 0.0;
    var centroidX = 0.0;
    var centroidY = 0.0;
    for (var index = 0; index < points.length; index++) {
      final current = points[index];
      final next = points[(index + 1) % points.length];
      final cross = current.dx * next.dy - next.dx * current.dy;
      twiceArea += cross;
      centroidX += (current.dx + next.dx) * cross;
      centroidY += (current.dy + next.dy) * cross;
    }
    if (twiceArea.abs() < 1e-8) return Offset.zero;
    return Offset(
      centroidX / (3 * twiceArea),
      centroidY / (3 * twiceArea),
    );
  }

  static List<Offset> _sampleSourceLobe() {
    final metrics = _sourceLobePath.computeMetrics().toList(growable: false);
    if (metrics.isEmpty) return const <Offset>[];
    final metric = metrics.first;
    return List<Offset>.generate(
      _lobeSamplesCount,
      (index) {
        final tangent = metric.getTangentForOffset(
          metric.length * index / _lobeSamplesCount,
        );
        return tangent?.position ?? Offset.zero;
      },
      growable: false,
    );
  }

  static Path _originalLobePath() {
    // هذا هو مقطع الامتداد والكرة من SVG المقدم سابقاً، دون فصل أو إعادة رسم.
    return Path()
      ..moveTo(18.02, 49.48)
      ..cubicTo(14.2, 50.87, 10.4, 52.69, 7.18, 55.21)
      ..cubicTo(6.76, 55.53, 6.31, 55.83, 5.93, 56.2)
      ..cubicTo(5.65, 56.47, 5.43, 56.79, 5.19, 57.09)
      ..cubicTo(4.41, 58.04, 3.74, 59.04, 3.32, 60.21)
      ..cubicTo(3.1, 60.82, 2.87, 61.49, 2.9, 62.15)
      ..cubicTo(2.96, 63.51, 3.68, 64.85, 4.28, 66.03)
      ..cubicTo(4.67, 66.77, 5.01, 67.52, 5.45, 68.23)
      ..cubicTo(6.43, 69.82, 7.47, 71.32, 8.08, 73.11)
      ..cubicTo(8.43, 74.15, 8.71, 75.37, 8.71, 76.47)
      ..cubicTo(8.71, 77.03, 8.6, 77.58, 8.49, 78.13)
      ..cubicTo(8.39, 78.67, 8.3, 79.22, 8.09, 79.74)
      ..cubicTo(7.95, 80.11, 7.73, 80.45, 7.55, 80.81)
      ..cubicTo(7.32, 81.24, 7.14, 81.71, 6.84, 82.11)
      ..cubicTo(6.53, 82.52, 6.13, 82.8, 5.74, 83.13)
      ..cubicTo(5.42, 83.4, 5.13, 83.7, 4.78, 83.93)
      ..cubicTo(4.37, 84.2, 3.9, 84.38, 3.45, 84.58)
      ..cubicTo(2.23, 85.13, 1, 85.47, -0.36, 85.43)
      ..cubicTo(-1.05, 85.41, -1.67, 85.21, -2.33, 85.01)
      ..cubicTo(-4.08, 84.5, -5.9, 83.44, -7.02, 81.95)
      ..cubicTo(-7.32, 81.55, -7.5, 81.1, -7.72, 80.65)
      ..cubicTo(-8.31, 79.44, -8.72, 78.22, -8.77, 76.85)
      ..cubicTo(-8.83, 75.35, -8.43, 73.78, -7.88, 72.39)
      ..cubicTo(-7.13, 70.47, -5.81, 68.89, -4.76, 67.14)
      ..cubicTo(-4.5, 66.71, -4.3, 66.26, -4.07, 65.82)
      ..cubicTo(-3.49, 64.75, -2.83, 63.64, -2.74, 62.4)
      ..cubicTo(-2.61, 60.77, -3.47, 59.22, -4.38, 57.94)
      ..cubicTo(-4.77, 57.39, -5.15, 56.79, -5.65, 56.34)
      ..cubicTo(-6.11, 55.92, -6.68, 55.62, -7.17, 55.22)
      ..cubicTo(-10.24, 52.72, -13.95, 50.93, -17.67, 49.6)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _ObservantKineticLogoPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
