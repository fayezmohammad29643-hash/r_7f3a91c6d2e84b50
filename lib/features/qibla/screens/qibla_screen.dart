import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:provider/provider.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';

class QiblaScreen extends StatefulWidget {
  const QiblaScreen({super.key});

  @override
  State<QiblaScreen> createState() => _QiblaScreenState();
}

class _QiblaScreenState extends State<QiblaScreen> {
  double _qiblaBearing = 0.0;

  @override
  void initState() {
    super.initState();
    _calculateQiblaBearing();
  }

  // حساب زاوية القبلة فلكياً
  double _calculateQibla(double lat, double lon) {
    const double kaabaLatDeg = 21.422487;
    const double kaabaLonDeg = 39.826206;

    final double latRad = lat * (math.pi / 180);
    final double lonRad = lon * (math.pi / 180);
    final double kaabaLatRad = kaabaLatDeg * (math.pi / 180);
    final double kaabaLonRad = kaabaLonDeg * (math.pi / 180);

    final double deltaLon = kaabaLonRad - lonRad;

    final double x = math.sin(deltaLon);
    final double y = math.cos(latRad) * math.tan(kaabaLatRad) - math.sin(latRad) * math.cos(deltaLon);

    final double bearing = math.atan2(x, y);
    return (bearing * 180 / math.pi + 360) % 360;
  }

  void _calculateQiblaBearing() {
    final settings = Provider.of<SettingsProvider>(context, listen: false).settings;
    setState(() {
      _qiblaBearing = _calculateQibla(settings.latitude, settings.longitude);
    });
  }

  @override
  Widget build(BuildContext context) {
    final settingsProvider = context.watch<SettingsProvider>();
    final settings = settingsProvider.settings;
    final palette = settingsProvider.currentPalette;
    final isAr = settingsProvider.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final cityName = settings.cityName.isNotEmpty ? settings.cityName : (isAr ? 'مكة المكرمة' : 'Makkah');

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settingsProvider.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isAr ? 'اتجاه القبلة' : 'Qibla Direction',
          style: TextStyle(
            color: settingsProvider.appBackgroundTextColor,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: settingsProvider.appBackgroundTextColor),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: StreamBuilder<CompassEvent>(
          stream: FlutterCompass.events,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(child: CircularProgressIndicator(color: palette.primary));
            }

            if (snapshot.hasError || !snapshot.hasData || snapshot.data?.heading == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.explore_off_outlined, size: 64, color: AppColors.errorRed),
                      const SizedBox(height: 16),
                      Text(
                        isAr ? 'حساس البوصلة غير متوفر أو معطل في هذا الجهاز' : 'Compass sensor is not available',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isAr
                            ? 'زاوية القبلة لموقعك: ${NumberFormatterService.format(_qiblaBearing.toStringAsFixed(1), isArabicDigits: isArabicDigits)}° من الشمال'
                            : 'Qibla angle: ${NumberFormatterService.format(_qiblaBearing.toStringAsFixed(1), isArabicDigits: isArabicDigits)}° from North',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              );
            }

            final double heading = snapshot.data!.heading!;
            final double qiblaAngleDiff = _qiblaBearing - heading;
            final double radians = qiblaAngleDiff * (math.pi / 180);

            // دقة التوجيه باتجاه القبلة (ضمن نطاق 3 درجات)
            final bool isFacingQibla = ((heading - _qiblaBearing).abs() < 3.0) ||
                (360 - (heading - _qiblaBearing).abs()) < 3.0;

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
              child: Column(
                children: [
                  // 1. بطاقة الحالة العلوية المتأثرة بالسمة
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 20.0),
                    decoration: BoxDecoration(
                      color: isFacingQibla ? palette.lightContainer : Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isFacingQibla ? palette.primary : AppColors.borderLight,
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          cityName,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isFacingQibla
                              ? (isAr ? 'أنت الآن باتجاه القبلة تماماً' : 'You are now directly facing the Qibla')
                              : '${isAr ? "زاوية القبلة" : "Qibla Angle"}: ${NumberFormatterService.format(_qiblaBearing.toStringAsFixed(0), isArabicDigits: isArabicDigits)}°',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: isFacingQibla ? FontWeight.w600 : FontWeight.w500,
                            color: isFacingQibla ? palette.primary : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  // 2. قرص البوصلة وسهم وسجادة القبلة
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      // قرص البوصلة
                      Transform.rotate(
                        angle: -heading * (math.pi / 180),
                        child: Container(
                          width: 270,
                          height: 270,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border: Border.all(
                              color: AppColors.borderLight,
                              width: 3.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 16,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned(
                                top: 12,
                                child: Text('S', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textSecondary, fontSize: 16)),
                              ),
                              Positioned(
                                right: 14,
                                child: Text('W', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textSecondary, fontSize: 16)),
                              ),
                              Positioned(
                                bottom: 12,
                                child: Text('N', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.errorRed, fontSize: 16)),
                              ),
                              Positioned(
                                left: 14,
                                child: Text('E', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textSecondary, fontSize: 16)),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // سهم وسجادة القبلة
                      Transform.rotate(
                        angle: radians,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.navigation_rounded,
                              size: 64,
                              color: palette.primary,
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: palette.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                isAr ? 'القبلة' : 'Qibla',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            _buildPrayerRugGraphic(palette, isFacingQibla),
                            const SizedBox(height: 30),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const Spacer(),

                  // 3. النص الإرشادي للمعايرة
                  Text(
                    isAr
                        ? 'ثبّت جهازك ثم قم بتدويره ببطء لمعايرة البوصلة.'
                        : 'Hold your device steady, then rotate it slowly to calibrate the compass.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPrayerRugGraphic(AppPalette palette, bool isFacingQibla) {
    return Container(
      width: 32,
      height: 48,
      decoration: BoxDecoration(
        color: palette.primary,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(8),
          topRight: Radius.circular(8),
          bottomLeft: Radius.circular(2),
          bottomRight: Radius.circular(2),
        ),
        border: Border.all(color: palette.lightContainer, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 4,
            child: Container(
              width: 16,
              height: 10,
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.white, width: 1.2),
                  left: BorderSide(color: Colors.white, width: 1.2),
                  right: BorderSide(color: Colors.white, width: 1.2),
                ),
                borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
              ),
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}
