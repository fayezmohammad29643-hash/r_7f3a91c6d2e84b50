import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../models/dhikr_model.dart';

/// نافذة خيارات المشاركة الذكية للذكر (نص منسق / صورة 1080p / نسخ)
class DhikrShareSheet extends StatefulWidget {
  final DhikrItem dhikr;
  final AppPalette palette;
  final bool isAr;

  const DhikrShareSheet({
    super.key,
    required this.dhikr,
    required this.palette,
    required this.isAr,
  });

  static Future<void> show(
    BuildContext context, {
    required DhikrItem dhikr,
    required AppPalette palette,
    required bool isAr,
  }) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => DhikrShareSheet(
        dhikr: dhikr,
        palette: palette,
        isAr: isAr,
      ),
    );
  }

  @override
  State<DhikrShareSheet> createState() => _DhikrShareSheetState();
}

class _DhikrShareSheetState extends State<DhikrShareSheet> {
  bool _isGeneratingImage = false;

  String _buildFormattedText() {
    final buffer = StringBuffer();
    buffer.writeln(widget.dhikr.zekr);
    buffer.writeln();

    if (widget.dhikr.description.isNotEmpty) {
      buffer.writeln('• الفضل والشرح: ${widget.dhikr.description}');
    }

    if (widget.dhikr.reference.isNotEmpty) {
      buffer.writeln('• المصدر: ${widget.dhikr.reference}');
    }

    if (widget.dhikr.count > 1) {
      buffer.writeln('• التكرار: ${widget.dhikr.count} مرات');
    }

    buffer.writeln();
    buffer.writeln('— تمت المشاركة عبر تطبيق ملتزم 🕋');
    return buffer.toString().trim();
  }

  Future<void> _shareAsText() async {
    final text = _buildFormattedText();
    Navigator.pop(context);
    await Share.share(text);
  }

  Future<void> _copyText() async {
    final text = _buildFormattedText();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.isAr ? 'تم نسخ الذكر وملحقاته بنجاح' : 'Dhikr copied to clipboard'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _shareAs1080pImage() async {
    setState(() => _isGeneratingImage = true);

    try {
      final recorder = ui.PictureRecorder();
      const double size = 1080.0;
      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

      // 1. رسم خلفية بتدرج السمة النشطة
      final bgPaint = Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          const Offset(size, size),
          [
            widget.palette.primary,
            widget.palette.dark,
          ],
        );
      canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), bgPaint);

      // 2. إطار داخلي ناعم
      final borderPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0;
      final innerRect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(48, 48, size - 96, size - 96),
        const Radius.circular(32),
      );
      canvas.drawRRect(innerRect, borderPaint);

      // 3. رأس البطاقة: التصنيف واسم التطبيق
      final headerPainter = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: widget.dhikr.category.isNotEmpty ? widget.dhikr.category : 'حياة المسلم',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 34,
                fontWeight: FontWeight.bold,
                fontFamily: 'PlaypenSansArabic',
              ),
            ),
          ],
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
      )..layout(maxWidth: size - 160);
      headerPainter.paint(canvas, const Offset(80, 80));

      final appBadgePainter = TextPainter(
        text: const TextSpan(
          text: 'تطبيق ملتزم 🕋',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 26,
            fontWeight: FontWeight.w600,
            fontFamily: 'PlaypenSansArabic',
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.left,
      )..layout(maxWidth: 300);
      appBadgePainter.paint(canvas, Offset(size - 80 - appBadgePainter.width, 85));

      // 4. خط فاصل علوي
      final linePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..strokeWidth = 2.0;
      canvas.drawLine(const Offset(80, 145), const Offset(size - 80, 145), linePaint);

      // 5. نص الذكر الرئيسي في المنتصف
      final zekrText = widget.dhikr.zekr;
      final double zekrFontSize = zekrText.length > 250 ? 32.0 : (zekrText.length > 120 ? 38.0 : 44.0);

      final zekrPainter = TextPainter(
        text: TextSpan(
          text: zekrText,
          style: TextStyle(
            color: Colors.white,
            fontSize: zekrFontSize,
            height: 1.8,
            fontWeight: FontWeight.w600,
            fontFamily: 'PlaypenSansArabic',
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
      )..layout(maxWidth: size - 170);

      // تمركز نص الذكر رأسياً
      final double zekrY = 175 + ((720 - zekrPainter.height) / 2).clamp(10.0, 200.0);
      zekrPainter.paint(canvas, Offset((size - zekrPainter.width) / 2, zekrY));

      // 6. تذييل البطاقة (الشرح والمصدر)
      final footerText = [
        if (widget.dhikr.description.isNotEmpty) widget.dhikr.description,
        if (widget.dhikr.reference.isNotEmpty) 'المصدر: ${widget.dhikr.reference}',
      ].join(' • ');

      if (footerText.isNotEmpty) {
        final footerPainter = TextPainter(
          text: TextSpan(
            text: footerText,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 24,
              height: 1.5,
              fontWeight: FontWeight.w500,
              fontFamily: 'PlaypenSansArabic',
            ),
          ),
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.center,
          maxLines: 3,
          ellipsis: '...',
        )..layout(maxWidth: size - 160);
        footerPainter.paint(canvas, Offset((size - footerPainter.width) / 2, size - 170));
      }

      // تحويل الرسم إلى صورة PNG
      final picture = recorder.endRecording();
      final image = await picture.toImage(size.toInt(), size.toInt());
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final pngBytes = byteData!.buffer.asUint8List();

      // حفظ الصورة المؤقتة ومشاركتها
      final tempDir = await getTemporaryDirectory();
      final filePath = '${tempDir.path}/observant_dhikr_${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File(filePath);
      await file.writeAsBytes(pngBytes, flush: true);

      if (mounted) {
        Navigator.pop(context);
        await Share.shareXFiles(
          [XFile(file.path)],
          text: widget.dhikr.zekr,
        );
      }
    } catch (e) {
      debugPrint('Error generating 1080p image: $e');
      if (mounted) {
        setState(() => _isGeneratingImage = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.isAr ? 'تعذر إنشاء الصورة، جرب مشاركة النص' : 'Failed to generate image')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: AppColors.borderLight,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              widget.isAr ? 'مشاركة الذكر' : 'Share Dhikr',
              style: const TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),

            // 1. خيار المشاركة كنص
            _buildOptionRow(
              icon: Icons.text_snippet_outlined,
              title: widget.isAr ? 'مشاركة كنص منسق' : 'Share as Formatted Text',
              subtitle: widget.isAr ? 'إرسال نص الذكر والشرح والتخريج' : 'Share text with attachments',
              onTap: _shareAsText,
            ),
            const Divider(height: 1, color: AppColors.borderLight),

            // 2. خيار المشاركة كصورة 1080x1080
            _buildOptionRow(
              icon: Icons.image_outlined,
              title: widget.isAr ? 'مشاركة كصورة مربعة (1080×1080)' : 'Share as Square Image (1080p)',
              subtitle: widget.isAr ? 'تصميم أنيق عالي الدقة للنشر والتواصل' : 'High quality design for sharing',
              isLoading: _isGeneratingImage,
              onTap: _isGeneratingImage ? null : _shareAs1080pImage,
            ),
            const Divider(height: 1, color: AppColors.borderLight),

            // 3. خيار نسخ النص للحافظة
            _buildOptionRow(
              icon: Icons.copy_rounded,
              title: widget.isAr ? 'نسخ النص إلى الحافظة' : 'Copy to Clipboard',
              subtitle: widget.isAr ? 'نسخ كامل الذكر مع الملحقات' : 'Copy complete text',
              onTap: _copyText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOptionRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
    bool isLoading = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: widget.palette.lightContainer,
                shape: BoxShape.circle,
              ),
              child: isLoading
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: widget.palette.primary),
                    )
                  : Icon(icon, size: 20, color: widget.palette.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              widget.isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
              color: widget.palette.primary,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
