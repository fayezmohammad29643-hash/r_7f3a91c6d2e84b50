// ============================================================================
// FILE: lib/features/settings/screens/schedule_background_editor_screen.dart
// Description: شاشة تعديل خلفية الجدول بتصميم قريب من تليجرام.
//  - الصورة بملء الشاشة؛ اسحب للتحريك واقرص أو انقر مرتين للتكبير.
//  - كبسولة سفلية: [قص وتدوير] [تعديل: ألوان / ضبابية / منحنيات].
//  - أزرار أيقونات فقط: إغلاق، معاينة الجدول، إعادة ضبط، حفظ.
// ============================================================================

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';
import '../widgets/schedule_background_baker.dart';
import '../widgets/schedule_background_image.dart';

enum _Tool { none, crop, edit }

enum _Tab { adjust, blur, curves }

class ScheduleBackgroundEditorScreen extends StatefulWidget {
  const ScheduleBackgroundEditorScreen({
    super.key,
    required this.imagePath,
    required this.isArabic,
    required this.accentColor,
    required this.veilColor,
    this.isExisting = false,
    this.hasBaked = false,
    this.initialEdit = const ScheduleBackgroundEdit(),
  });

  /// مسار الصورة الأصلية (جديدة من المعرض، أو المحفوظة عند إعادة التعديل).
  final String imagePath;
  final bool isArabic;
  final Color accentColor;

  /// لون خلفية التطبيق (للتخفيف ولألوان المعاينة).
  final Color veilColor;

  /// true عند تعديل الخلفية المحفوظة (لا يُعاد نسخ الملف الأصلي).
  final bool isExisting;

  /// هل للخلفية المحفوظة نسخة منحنيات مخبوزة؟
  final bool hasBaked;
  final ScheduleBackgroundEdit initialEdit;

  @override
  State<ScheduleBackgroundEditorScreen> createState() => _ScheduleBackgroundEditorScreenState();
}

class _ScheduleBackgroundEditorScreenState extends State<ScheduleBackgroundEditorScreen> {
  late ScheduleBackgroundEdit _edit = widget.initialEdit;
  late ScheduleBackgroundEdit _initial = widget.initialEdit;

  Size _vp = Size.zero;
  _Tool _tool = _Tool.none;
  _Tab _tab = _Tab.adjust;
  int _curveChannel = 0;
  int _curveIndex = 0;
  bool _saving = false;
  bool _showMock = true;

  Offset _doubleTapPos = Offset.zero;
  double _lastScale = 1;
  double _blurStartRadius = .3;
  double _blurStartAngle = 0;

  ui.Image? _src;
  ui.Image? _curvesPreview;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Timer? _curvesTimer;
  int _curvesToken = 0;

  bool get _isAr => widget.isArabic;
  bool get _dirty => !_edit.sameAs(_initial);
  Color get _hi => Color.lerp(widget.accentColor, Colors.white, .6)!;

  @override
  void initState() {
    super.initState();
    _stream = FileImage(File(widget.imagePath)).resolve(ImageConfiguration.empty);
    _listener = ImageStreamListener(
      (info, _) {
        if (!mounted) return;
        final img = info.image;
        _src?.dispose();
        _src = img.clone();
        setState(() {
          if (_edit.srcWidth != img.width || _edit.srcHeight != img.height) {
            _edit = _edit.copyWith(srcWidth: img.width, srcHeight: img.height);
            _initial = _initial.copyWith(srcWidth: img.width, srcHeight: img.height);
          }
        });
        if (!_edit.curves.isIdentity) _scheduleCurvesPreview();
      },
      onError: (_, __) {},
    );
    _stream!.addListener(_listener!);
  }

  @override
  void dispose() {
    _curvesTimer?.cancel();
    if (_listener != null) _stream?.removeListener(_listener!);
    _src?.dispose();
    _curvesPreview?.dispose();
    super.dispose();
  }

  // ───────────────────────── المنطق ─────────────────────────

  void _scheduleCurvesPreview() {
    _curvesTimer?.cancel();
    if (_edit.curves.isIdentity) {
      _curvesToken++;
      final old = _curvesPreview;
      setState(() => _curvesPreview = null);
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      return;
    }
    _curvesTimer = Timer(const Duration(milliseconds: 160), _runCurvesPreview);
  }

  Future<void> _runCurvesPreview() async {
    final src = _src;
    if (src == null) return;
    final token = ++_curvesToken;
    final img = await ScheduleBackgroundBaker.process(src, _edit.curves, ScheduleBackgroundBaker.previewSide);
    if (!mounted || token != _curvesToken || img == null) {
      img?.dispose();
      return;
    }
    final old = _curvesPreview;
    setState(() => _curvesPreview = img);
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _toggleTool(_Tool t) {
    HapticFeedback.selectionClick();
    setState(() => _tool = _tool == t ? _Tool.none : t);
  }

  void _reset() {
    HapticFeedback.selectionClick();
    setState(() {
      _edit = ScheduleBackgroundEdit(srcWidth: _edit.srcWidth, srcHeight: _edit.srcHeight);
    });
    _scheduleCurvesPreview();
  }

  void _toggleZoom() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_edit.zoom > 1.05) {
        _edit = _edit.copyWith(zoom: 1, nx: 0, ny: 0);
      } else {
        _edit = _edit.withGesture(_vp, focal: _doubleTapPos - _vp.center(Offset.zero), zoomFactor: 2.5);
      }
    });
  }

  bool get _blurHandlesActive =>
      _tool == _Tool.edit &&
      _tab == _Tab.blur &&
      (_edit.blurMode == ScheduleBlurMode.linear || _edit.blurMode == ScheduleBlurMode.radial);

  bool get _curvesActive => _tool == _Tool.edit && _tab == _Tab.curves;

  Future<void> _apply() async {
    if (_saving) return;
    HapticFeedback.lightImpact();
    setState(() => _saving = true);

    Uint8List? baked;
    var keepBaked = false;
    var failed = false;
    if (!_edit.curves.isIdentity) {
      final unchanged =
          widget.isExisting && widget.hasBaked && _edit.curves.isCloseTo(widget.initialEdit.curves);
      if (unchanged) {
        keepBaked = true;
      } else if (_src != null) {
        baked = await ScheduleBackgroundBaker.bakePng(_src!, _edit.curves);
        failed = baked == null;
      } else {
        failed = true;
      }
    }

    if (!mounted) return;
    var ok = false;
    if (!failed) {
      ok = await context.read<SettingsProvider>().saveScheduleBackground(
            sourcePath: widget.imagePath,
            edit: _edit,
            bakedPng: baked,
            keepBaked: keepBaked,
          );
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isAr ? 'تعذّر حفظ الصورة' : 'Could not save the image')),
      );
    }
  }

  Future<bool?> _confirmDiscard() => showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _isAr ? 'تجاهل التعديلات؟' : 'Discard changes?',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_isAr ? 'متابعة' : 'Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_isAr ? 'تجاهل' : 'Discard'),
            ),
          ],
        ),
      );

  // ───────────────────────── الواجهة ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final overrideImage = _edit.curves.isIdentity ? null : _curvesPreview;

    return PopScope(
      canPop: _saving ? false : !(widget.isExisting && _dirty),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        final discard = await _confirmDiscard();
        if (discard == true && context.mounted) Navigator.of(context).pop(false);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: LayoutBuilder(
            builder: (context, constraints) {
              _vp = Size(constraints.maxWidth, constraints.maxHeight);
              return Stack(
                children: [
                  // الصورة (إيماءات: تحريك / تكبير / نقر مزدوج)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
                      onDoubleTap: _toggleZoom,
                      onScaleStart: (_) => _lastScale = 1,
                      onScaleUpdate: (d) {
                        final factor = d.scale / _lastScale;
                        _lastScale = d.scale;
                        setState(() {
                          _edit = _edit.withGesture(
                            _vp,
                            focal: d.localFocalPoint - _vp.center(Offset.zero),
                            zoomFactor: factor,
                            pan: d.focalPointDelta,
                          );
                        });
                      },
                      child: ScheduleBackgroundImage(
                        path: widget.imagePath,
                        veilColor: widget.veilColor,
                        edit: _edit,
                        overrideImage: overrideImage,
                      ),
                    ),
                  ),

                  // شبكة ثلاثية أثناء القص
                  if (_tool == _Tool.crop)
                    const Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _GridPainter()))),

                  // معاينة شكل الجدول
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity: _showMock ? 1 : 0,
                        child: _MockSchedule(
                          veilColor: widget.veilColor,
                          accent: widget.accentColor,
                          isArabic: _isAr,
                          topPadding: topPad + 64,
                        ),
                      ),
                    ),
                  ),

                  // مقابض الضبابية (قطري / طولي)
                  if (_blurHandlesActive)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (_) {
                          _blurStartRadius = _edit.blurRadius;
                          _blurStartAngle = _edit.blurAngle;
                        },
                        onScaleUpdate: (d) => setState(() {
                          _edit = _edit.copyWith(
                            blurCx: (_edit.blurCx + d.focalPointDelta.dx / _vp.width).clamp(0.0, 1.0).toDouble(),
                            blurCy: (_edit.blurCy + d.focalPointDelta.dy / _vp.height).clamp(0.0, 1.0).toDouble(),
                            blurRadius: (_blurStartRadius * d.scale).clamp(.08, 1.2).toDouble(),
                            blurAngle: _edit.blurMode == ScheduleBlurMode.linear
                                ? _blurStartAngle + d.rotation
                                : _edit.blurAngle,
                          );
                        }),
                        child: CustomPaint(painter: _BlurHandlesPainter(_edit)),
                      ),
                    ),

                  // محرر المنحنيات
                  if (_curvesActive)
                    Positioned(
                      left: 20,
                      right: 20,
                      top: topPad + 76,
                      bottom: bottomPad + 270,
                      child: _buildCurves(),
                    ),

                  // الشريط العلوي: إغلاق + معاينة الجدول
                  Positioned(
                    top: topPad + 8,
                    left: 12,
                    right: 12,
                    child: Row(
                      children: [
                        _round(
                          icon: Icons.close_rounded,
                          tooltip: _isAr ? 'إغلاق' : 'Close',
                          onTap: _saving ? null : () => Navigator.of(context).maybePop(),
                        ),
                        const Spacer(),
                        _round(
                          icon: _showMock ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                          tooltip: _isAr ? 'معاينة الجدول' : 'Schedule preview',
                          onTap: () => setState(() => _showMock = !_showMock),
                        ),
                      ],
                    ),
                  ),

                  // اللوحات + الشريط السفلي
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: bottomPad + 12,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.bottomCenter,
                          child: switch (_tool) {
                            _Tool.crop => _panel(_buildCropPanel()),
                            _Tool.edit => _panel(_buildEditPanel()),
                            _Tool.none => const SizedBox(width: double.infinity),
                          },
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _round(
                              icon: Icons.restart_alt_rounded,
                              tooltip: _isAr ? 'إعادة ضبط' : 'Reset',
                              onTap: _saving ? null : _reset,
                            ),
                            _buildCapsule(),
                            _round(
                              icon: Icons.check_rounded,
                              tooltip: _isAr ? 'حفظ' : 'Save',
                              onTap: _saving ? null : _apply,
                              background: Colors.white,
                              foreground: widget.accentColor,
                              busy: _saving,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _round({
    required IconData icon,
    required VoidCallback? onTap,
    String? tooltip,
    Color? background,
    Color foreground = Colors.white,
    bool busy = false,
  }) {
    final bg = background ?? Colors.black.withValues(alpha: .5);
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: foreground),
                    )
                  : Icon(icon, color: onTap == null ? foreground.withValues(alpha: .4) : foreground),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCapsule() => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _capsuleItem(Icons.crop_rotate_rounded, _tool == _Tool.crop, () => _toggleTool(_Tool.crop)),
            _capsuleItem(Icons.auto_fix_high_rounded, _tool == _Tool.edit, () => _toggleTool(_Tool.edit)),
          ],
        ),
      );

  Widget _capsuleItem(IconData icon, bool selected, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 56,
          height: 40,
          decoration: BoxDecoration(
            color: selected ? Colors.white.withValues(alpha: .24) : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Icon(icon, color: selected ? _hi : Colors.white),
        ),
      );

  Widget _panel(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .58),
          borderRadius: BorderRadius.circular(22),
        ),
        child: child,
      );

  // ───────────────────────── القص والتدوير ─────────────────────────

  Widget _buildCropPanel() => Row(
        children: [
          IconButton(
            tooltip: _isAr ? 'قلب' : 'Flip',
            onPressed: () => setState(() => _edit = _edit.copyWith(flipH: !_edit.flipH)),
            icon: Icon(Icons.flip_rounded, color: _edit.flipH ? _hi : Colors.white),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _edit.angle.toStringAsFixed(1),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                _AngleRuler(
                  angle: _edit.angle,
                  indicator: _hi,
                  onChanged: (v) => setState(() => _edit = _edit.copyWith(angle: v)),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: _isAr ? 'تدوير' : 'Rotate',
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() {
                _edit = _edit.copyWith(quarterTurns: (_edit.quarterTurns + 1) % 4, nx: 0, ny: 0);
              });
            },
            icon: const Icon(Icons.rotate_90_degrees_ccw_rounded, color: Colors.white),
          ),
        ],
      );

  // ───────────────────────── التعديل ─────────────────────────

  Widget _buildEditPanel() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _tabIcon(Icons.tune_rounded, _Tab.adjust),
              _tabIcon(Icons.water_drop_outlined, _Tab.blur),
              _tabIcon(Icons.show_chart_rounded, _Tab.curves),
            ],
          ),
          const SizedBox(height: 6),
          switch (_tab) {
            _Tab.adjust => _buildAdjust(),
            _Tab.blur => _buildBlur(),
            _Tab.curves => _buildCurveChannels(),
          },
        ],
      );

  Widget _tabIcon(IconData icon, _Tab tab) => IconButton(
        onPressed: () => setState(() => _tab = tab),
        icon: Icon(icon, color: _tab == tab ? _hi : Colors.white, size: 26),
      );

  Widget _buildAdjust() {
    final rows = <Widget>[
      _sliderRow(_isAr ? 'تحسين' : 'Enhance', _edit.enhance, 0, 1,
          (v) => _edit.copyWith(enhance: v), _edit.copyWith(enhance: 0)),
      _sliderRow(_isAr ? 'تفتيح' : 'Exposure', _edit.exposure, -1, 1,
          (v) => _edit.copyWith(exposure: v), _edit.copyWith(exposure: 0)),
      _sliderRow(_isAr ? 'تباين' : 'Contrast', _edit.contrast, -1, 1,
          (v) => _edit.copyWith(contrast: v), _edit.copyWith(contrast: 0)),
      _sliderRow(_isAr ? 'دفء' : 'Warmth', _edit.warmth, -1, 1,
          (v) => _edit.copyWith(warmth: v), _edit.copyWith(warmth: 0)),
      _sliderRow(_isAr ? 'تشبّع' : 'Saturation', _edit.saturation, -1, 1,
          (v) => _edit.copyWith(saturation: v), _edit.copyWith(saturation: 0)),
      _sliderRow(_isAr ? 'تخفيف' : 'Fade', _edit.fade, 0, .85,
          (v) => _edit.copyWith(fade: v), _edit.copyWith(fade: 0)),
    ];
    return SizedBox(height: 132, child: ListView(padding: EdgeInsets.zero, children: rows));
  }

  /// صف شريط تمرير؛ النقر المزدوج على الاسم يعيد القيمة للصفر.
  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    ScheduleBackgroundEdit Function(double) update,
    ScheduleBackgroundEdit reset,
  ) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: () => setState(() => _edit = reset),
            child: SizedBox(
              width: 58,
              child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                onChanged: (v) => setState(() => _edit = update(v)),
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: Text(
              '${(value / max * 100).round()}',
              textAlign: TextAlign.end,
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBlur() {
    Widget mode(IconData icon, ScheduleBlurMode m, String tip) => IconButton(
          tooltip: tip,
          onPressed: () => setState(() => _edit = _edit.copyWith(blurMode: m)),
          icon: Icon(icon, size: 28, color: _edit.blurMode == m ? _hi : Colors.white),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            mode(Icons.blur_off_rounded, ScheduleBlurMode.off, _isAr ? 'إيقاف' : 'Off'),
            mode(Icons.blur_linear_rounded, ScheduleBlurMode.linear, _isAr ? 'طولي' : 'Linear'),
            mode(Icons.blur_circular_rounded, ScheduleBlurMode.radial, _isAr ? 'قُطري' : 'Radial'),
            mode(Icons.blur_on_rounded, ScheduleBlurMode.full, _isAr ? 'كامل' : 'Full'),
          ],
        ),
        SizedBox(
          height: 44,
          child: _edit.blurMode == ScheduleBlurMode.off
              ? const SizedBox.shrink()
              : SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: Slider(
                    value: _edit.blurAmount,
                    onChanged: (v) => setState(() => _edit = _edit.copyWith(blurAmount: v)),
                  ),
                ),
        ),
      ],
    );
  }

  // ───────────────────────── المنحنيات ─────────────────────────

  static const List<Color> _channelColors = [
    Colors.white,
    Color(0xFFFF5252),
    Color(0xFF4CAF50),
    Color(0xFF2196F3),
  ];

  Widget _buildCurveChannels() => SizedBox(
        height: 64,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (var i = 0; i < 4; i++)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _curveChannel = i),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: _channelColors[i], width: 2.5),
                      color: _curveChannel == i ? _channelColors[i].withValues(alpha: .35) : Colors.transparent,
                    ),
                    child: _curveChannel == i ? Icon(Icons.circle, size: 12, color: _channelColors[i]) : null,
                  ),
                ),
              ),
          ],
        ),
      );

  void _setCurvePoint(Offset pos, Size size) {
    final y = 1 - pos.dy / size.height;
    setState(() {
      _edit = _edit.copyWith(curves: _edit.curves.withPoint(_curveChannel, _curveIndex, y));
    });
    _scheduleCurvesPreview();
  }

  Widget _buildCurves() => LayoutBuilder(
        builder: (context, c) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            _curveIndex = (d.localPosition.dx / c.maxWidth * 4).round().clamp(0, 4).toInt();
            _setCurvePoint(d.localPosition, c.biggest);
          },
          onPanUpdate: (d) => _setCurvePoint(d.localPosition, c.biggest),
          child: CustomPaint(
            size: c.biggest,
            painter: _CurvesPainter(_edit.curves, _curveChannel, _channelColors[_curveChannel]),
          ),
        ),
      );
}

// ───────────────────────── رسّامات مساعدة ─────────────────────────

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: .35)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void _dashed(Canvas canvas, Path path, Paint paint) {
  for (final metric in path.computeMetrics()) {
    var d = 0.0;
    while (d < metric.length) {
      canvas.drawPath(metric.extractPath(d, math.min(d + 8, metric.length)), paint);
      d += 14;
    }
  }
}

class _BlurHandlesPainter extends CustomPainter {
  const _BlurHandlesPainter(this.edit);
  final ScheduleBackgroundEdit edit;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final c = Offset(edit.blurCx * size.width, edit.blurCy * size.height);

    if (edit.blurMode == ScheduleBlurMode.radial) {
      final outer = edit.blurRadius * size.shortestSide;
      _dashed(canvas, Path()..addOval(Rect.fromCircle(center: c, radius: outer)), paint);
      _dashed(canvas, Path()..addOval(Rect.fromCircle(center: c, radius: outer * .55)), paint);
    } else {
      final half = edit.blurRadius * size.shortestSide * 1.2;
      final dir = Offset(math.cos(edit.blurAngle), math.sin(edit.blurAngle));
      final n = Offset(-math.sin(edit.blurAngle), math.cos(edit.blurAngle));
      final len = size.longestSide * 1.5;
      for (final k in [-half, -half / 2, half / 2, half]) {
        final m = c + n * k;
        _dashed(canvas, Path()..moveTo(m.dx - dir.dx * len, m.dy - dir.dy * len)..lineTo(m.dx + dir.dx * len, m.dy + dir.dy * len), paint);
      }
    }
    canvas.drawCircle(c, 7, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _BlurHandlesPainter old) => true;
}

class _CurvesPainter extends CustomPainter {
  const _CurvesPainter(this.curves, this.channel, this.color);
  final ScheduleBackgroundCurves curves;
  final int channel;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)),
      Paint()..color = Colors.black.withValues(alpha: .28),
    );
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: .55)
      ..strokeWidth = 1.2;
    for (var i = 0; i < 5; i++) {
      final x = size.width * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    final path = Path();
    for (var s = 0; s <= 64; s++) {
      final x = s / 64;
      final pt = Offset(x * size.width, (1 - curves.evaluate(channel, x)) * size.height);
      s == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
    for (var i = 0; i < 5; i++) {
      final pt = Offset(size.width * i / 4, (1 - curves.points[channel][i]) * size.height);
      canvas.drawCircle(pt, 8, Paint()..color = Colors.white);
      canvas.drawCircle(pt, 5, Paint()..color = color == Colors.white ? Colors.black54 : color);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvesPainter old) => true;
}

/// مسطرة زاوية الدوران (تشبه تليجرام): اسحب يمينًا/يسارًا.
class _AngleRuler extends StatelessWidget {
  const _AngleRuler({required this.angle, required this.onChanged, required this.indicator});
  final double angle;
  final Color indicator;
  final ValueChanged<double> onChanged;

  static const double _pxPerDegree = 7;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onChanged(
          (angle - d.delta.dx / _pxPerDegree).clamp(-ScheduleBackgroundEdit.maxAngle, ScheduleBackgroundEdit.maxAngle).toDouble(),
        ),
        onDoubleTap: () => onChanged(0),
        child: SizedBox(
          height: 36,
          width: double.infinity,
          child: CustomPaint(painter: _RulerPainter(angle, indicator)),
        ),
      );
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter(this.angle, this.indicator);
  final double angle;
  final Color indicator;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final tick = Paint()..strokeWidth = 1.4;
    for (var deg = -45; deg <= 45; deg++) {
      final x = cx + (deg - angle) * _AngleRuler._pxPerDegree;
      if (x < 0 || x > size.width) continue;
      final major = deg % 5 == 0;
      tick.color = Colors.white.withValues(alpha: major ? .85 : .45);
      final h = major ? 16.0 : 9.0;
      canvas.drawLine(Offset(x, size.height / 2 - h / 2), Offset(x, size.height / 2 + h / 2), tick);
    }
    canvas.drawLine(
      Offset(cx, 2),
      Offset(cx, size.height - 2),
      Paint()
        ..color = indicator
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) => old.angle != angle;
}

/// جدول تجريبي يُرسم فوق الصورة ليرى المستخدم وضوح النصوص.
class _MockSchedule extends StatelessWidget {
  const _MockSchedule({
    required this.veilColor,
    required this.accent,
    required this.isArabic,
    required this.topPadding,
  });

  final Color veilColor;
  final Color accent;
  final bool isArabic;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final dark = veilColor.computeLuminance() < 0.45;
    final primary = dark ? Colors.white : AppColors.textPrimary;

    final items = isArabic
        ? const [('مراجعة خطة الأسبوع', '٩:٠٠ ص – ١٠:٠٠ ص'), ('اجتماع الفريق', '١١:٠٠ ص – ١٢:٠٠ م'), ('قراءة وردي اليومي', '٤:٠٠ م – ٤:٣٠ م')]
        : const [('Review weekly plan', '9:00 AM – 10:00 AM'), ('Team meeting', '11:00 AM – 12:00 PM'), ('Daily reading', '4:00 PM – 4:30 PM')];

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topPadding, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isArabic ? 'اليوم' : 'Today',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: primary),
          ),
          const SizedBox(height: 14),
          for (final item in items)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .80),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 34,
                    decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.$1,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                        ),
                        const SizedBox(height: 3),
                        Text(item.$2, style: TextStyle(fontSize: 11.5, color: accent)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
