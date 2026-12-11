// ============================================================================
// FILE: lib/features/quran/widgets/playback_speed_dialog.dart
// Description: نافذة تحديد سرعة القراءة بالمسطرة المدرجة والمؤشر البارز بأسلوب تطبيق ملتزم
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../../core/services/quran_audio_service.dart';

class PlaybackSpeedDialog extends StatefulWidget {
  final AppPalette palette;
  final bool isAr;
  final bool isArabicDigits;

  const PlaybackSpeedDialog({
    super.key,
    required this.palette,
    required this.isAr,
    required this.isArabicDigits,
  });

  static Future<void> show(
    BuildContext context, {
    required AppPalette palette,
    required bool isAr,
    required bool isArabicDigits,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PlaybackSpeedDialog(
        palette: palette,
        isAr: isAr,
        isArabicDigits: isArabicDigits,
      ),
    );
  }

  @override
  State<PlaybackSpeedDialog> createState() => _PlaybackSpeedDialogState();
}

class _PlaybackSpeedDialogState extends State<PlaybackSpeedDialog> {
  late double _currentRate;

  @override
  void initState() {
    super.initState();
    _currentRate = QuranAudioService.instance.playbackRate;
  }

  void _updateSpeed(double newRate) {
    final clamped = double.parse(newRate.clamp(0.25, 2.0).toStringAsFixed(2));
    if ((clamped - _currentRate).abs() >= 0.01) {
      HapticFeedback.selectionClick();
      setState(() {
        _currentRate = clamped;
      });
      QuranAudioService.instance.setPlaybackRate(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final formattedRate = NumberFormatterService.format(
      _currentRate.toStringAsFixed(2),
      isArabicDigits: widget.isArabicDigits,
    );

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: MediaQuery.of(context).size.width * 0.84,
          padding: const EdgeInsets.fromLTRB(18.0, 14.0, 18.0, 20.0),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. الترويسة: زر الإغلاق وعنوان سرعة القراءة
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textSecondary),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    splashRadius: 18,
                    onPressed: () => Navigator.pop(context),
                  ),
                  Text(
                    widget.isAr ? 'سرعة القراءة' : 'Playback Speed',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 20), // موازنة بصرية لليسار
                ],
              ),

              const SizedBox(height: 18),

              // 2. مؤشر السرعة الكبير والبارز بالمنتصف
              Text(
                '${formattedRate}X',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: widget.palette.primary,
                  letterSpacing: 1.2,
                  fontFamily: 'monospace',
                ),
              ),

              const SizedBox(height: 14),

              // 3. المسطرة المدرجة التفاعلية (Graduated Ruler)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4.0),
                child: CustomPaint(
                  size: const Size(double.infinity, 32),
                  painter: _RulerPainter(
                    currentRate: _currentRate,
                    primaryColor: widget.palette.primary,
                  ),
                ),
              ),

              // 4. منزلق التحكم السلس بالسرعة
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 2.0,
                  activeTrackColor: widget.palette.primary,
                  inactiveTrackColor: AppColors.borderLight,
                  thumbColor: widget.palette.primary,
                  overlayColor: widget.palette.primary.withValues(alpha: 0.15),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Slider(
                  value: _currentRate,
                  min: 0.25,
                  max: 2.0,
                  divisions: 35, // خطوات بمقدار 0.05
                  onChanged: (val) => _updateSpeed(val),
                ),
              ),

              // 5. الأرقام الدليلية تحت المسطرة (0.25, 0.5, 1.0, 1.5, 2.0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [0.25, 0.5, 1.0, 1.5, 2.0].map((rate) {
                    final isSelected = (_currentRate - rate).abs() < 0.05;
                    final label = NumberFormatterService.format(
                      rate.toString(),
                      isArabicDigits: widget.isArabicDigits,
                    );

                    return InkWell(
                      onTap: () => _updateSpeed(rate),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 2.0),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                            color: isSelected ? widget.palette.primary : AppColors.textSecondary,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// رسام المسطرة المدرجة لخطوط القياس المتناسقة
class _RulerPainter extends CustomPainter {
  final double currentRate;
  final Color primaryColor;

  _RulerPainter({
    required this.currentRate,
    required this.primaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const minRate = 0.25;
    const maxRate = 2.0;
    const totalTicks = 35; // عدد علامات القياس

    final tickPaint = Paint()
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i <= totalTicks; i++) {
      final tickRate = minRate + (i * ((maxRate - minRate) / totalTicks));
      final x = (i / totalTicks) * size.width;

      final isMajor = (tickRate == 0.25 || tickRate == 0.5 || tickRate == 1.0 || tickRate == 1.5 || tickRate == 2.0);
      final isCurrent = (currentRate - tickRate).abs() <= ((maxRate - minRate) / totalTicks) / 2;

      final tickHeight = isMajor ? size.height * 0.90 : size.height * 0.45;

      if (isCurrent) {
        tickPaint.color = primaryColor;
        tickPaint.strokeWidth = 2.2;
      } else {
        tickPaint.color = isMajor ? AppColors.textSecondary : AppColors.borderLight;
        tickPaint.strokeWidth = 1.2;
      }

      final startY = size.height - tickHeight;
      canvas.drawLine(Offset(x, startY), Offset(x, size.height), tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter oldDelegate) {
    return oldDelegate.currentRate != currentRate || oldDelegate.primaryColor != primaryColor;
  }
}
