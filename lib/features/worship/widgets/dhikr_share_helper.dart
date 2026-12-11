import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../models/dhikr_model.dart';

/// محرك خدماتي لمشاركة وتوليد بطاقات الأذكار كنص أو صورة مربعة (1080×1080)
class DhikrShareHelper {
  DhikrShareHelper._();

  /// توليد النص المنسق للذكر مع ملحقاته
  static String buildFormattedText(DhikrItem dhikr) {
    final buffer = StringBuffer();
    buffer.writeln(dhikr.zekr);
    buffer.writeln();

    if (dhikr.description.isNotEmpty) {
      buffer.writeln('• الفضل والشرح: ${dhikr.description}');
    }

    if (dhikr.reference.isNotEmpty) {
      buffer.writeln('• المصدر: ${dhikr.reference}');
    }

    if (dhikr.count > 1) {
      buffer.writeln('• التكرار: ${dhikr.count} مرات');
    }

    buffer.writeln();
    buffer.writeln('— تمت المشاركة عبر تطبيق ملتزم 🕋');
    return buffer.toString().trim();
  }

  /// مشاركة الذكر كنص منسق
  static Future<void> shareAsText(DhikrItem dhikr) async {
    final text = buildFormattedText(dhikr);
    await Share.share(text);
  }

  /// نسخ الذكر وملحقاته إلى الحافظة
  static Future<void> copyFormattedText(BuildContext context, DhikrItem dhikr, bool isAr) async {
    final text = buildFormattedText(dhikr);
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isAr ? 'تم نسخ الذكر وملحقاته بنجاح' : 'Dhikr copied to clipboard'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// توليد ومشاركة صورة مربعة فائقة الدقة (1080×1080) بدون أي نص مصاحب
  static Future<bool> shareAsImage({
    required DhikrItem dhikr,
    required AppPalette palette,
  }) async {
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
            palette.primary,
            palette.dark,
          ],
        );
      canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), bgPaint);

      // 2. إطار داخلي ناعم وأنيق
      final borderPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.20)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0;
      final innerRect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(44, 44, size - 88, size - 88),
        const Radius.circular(32),
      );
      canvas.drawRRect(innerRect, borderPaint);

      // 3. رأس البطاقة: (اسم التطبيق على اليمين)
      final appBadgePainter = TextPainter(
        text: const TextSpan(
          text: 'تطبيق ملتزم 🕋',
          style: TextStyle(
            color: Colors.white,
            fontSize: 32,
            fontWeight: FontWeight.bold,
            fontFamily: 'PlaypenSansArabic',
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
      )..layout(maxWidth: 400);
      appBadgePainter.paint(canvas, Offset(size - 80 - appBadgePainter.width, 75));

      // 3. رأس البطاقة: (اسم التصنيف على اليسار)
      final categoryPainter = TextPainter(
        text: TextSpan(
          text: dhikr.category.isNotEmpty ? dhikr.category : 'حياة المسلم',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 28,
            fontWeight: FontWeight.w600,
            fontFamily: 'PlaypenSansArabic',
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.left,
      )..layout(maxWidth: 450);
      categoryPainter.paint(canvas, const Offset(80, 78));

      // 4. خط فاصل علوي
      final linePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..strokeWidth = 2.0;
      canvas.drawLine(const Offset(80, 135), const Offset(size - 80, 135), linePaint);

      // 5. تذييل البطاقة: المصدر والشرح منفصلين في سطرين
      double footerTopY = size - 80;

      // أ. سطر المصدر والتخريج بالأسفل
      if (dhikr.reference.isNotEmpty) {
        final refPainter = TextPainter(
          text: TextSpan(
            text: 'المصدر: ${dhikr.reference}',
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 24,
              fontWeight: FontWeight.w500,
              fontFamily: 'PlaypenSansArabic',
            ),
          ),
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.center,
          maxLines: 1,
          ellipsis: '...',
        )..layout(maxWidth: size - 160);

        footerTopY -= refPainter.height;
        refPainter.paint(canvas, Offset((size - refPainter.width) / 2, footerTopY));
        footerTopY -= 12;
      }

      // ب. سطر الشرح والفضل فوق المصدر
      if (dhikr.description.isNotEmpty) {
        final descPainter = TextPainter(
          text: TextSpan(
            text: dhikr.description,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 25,
              height: 1.45,
              fontWeight: FontWeight.w500,
              fontFamily: 'PlaypenSansArabic',
            ),
          ),
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.center,
          maxLines: 2,
          ellipsis: '...',
        )..layout(maxWidth: size - 160);

        footerTopY -= descPainter.height;
        descPainter.paint(canvas, Offset((size - descPainter.width) / 2, footerTopY));
        footerTopY -= 16;
      }

      // خط فاصل سفلي قبل الشرح والمصدر
      if (dhikr.description.isNotEmpty || dhikr.reference.isNotEmpty) {
        canvas.drawLine(Offset(120, footerTopY), Offset(size - 120, footerTopY), linePaint);
      }

      // 6. نص الذكر الرئيسي في المنتصف (بخط أكبر وواضح ومتناسق)
      final zekrText = dhikr.zekr;
      final double availableMiddleHeight = (footerTopY - 150).clamp(300.0, 750.0);

      final double zekrFontSize = zekrText.length > 280
          ? 32.0
          : (zekrText.length > 150
              ? 38.0
              : (zekrText.length > 80 ? 44.0 : 50.0));

      final zekrPainter = TextPainter(
        text: TextSpan(
          text: zekrText,
          style: TextStyle(
            color: Colors.white,
            fontSize: zekrFontSize,
            height: 1.85,
            fontWeight: FontWeight.bold,
            fontFamily: 'PlaypenSansArabic',
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
      )..layout(maxWidth: size - 160);

      // تمركز نص الذكر رأسياً في المساحة المتبقية
      final double zekrY = 150 + ((availableMiddleHeight - zekrPainter.height) / 2).clamp(10.0, 300.0);
      zekrPainter.paint(canvas, Offset((size - zekrPainter.width) / 2, zekrY));

      // تحويل الرسم إلى صورة PNG وحفظها
      final picture = recorder.endRecording();
      final image = await picture.toImage(size.toInt(), size.toInt());
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final pngBytes = byteData!.buffer.asUint8List();

      final tempDir = await getTemporaryDirectory();
      final filePath = '${tempDir.path}/dhikr_1080p_${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File(filePath);
      await file.writeAsBytes(pngBytes, flush: true);

      // مشاركة الصورة النقية بدون أي نص مرفق
      await Share.shareXFiles([XFile(file.path)]);
      return true;
    } catch (e) {
      debugPrint('DhikrShareHelper error: $e');
      return false;
    }
  }
}
