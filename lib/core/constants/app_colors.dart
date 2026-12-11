import 'package:flutter/material.dart';

/// نموذج يمثل سمة ألوان متكاملة للتطبيق
class AppPalette {
  final int id;
  final String nameAr;
  final String nameEn;
  final Color primary;        // اللون الرئيسي المعتمد للأيقونات والأزرار والإطارات
  final Color dark;           // لون داكن مميز للبطاقة والعناصر البارزة
  final Color lightContainer; // خلفية خافتة ناعمة للبطاقات والأيقونات
  final Color secondary;      // لون ثانوي متناسق
  final List<Color> cardGradient; // تدرج بطاقة الصلاة القادمة

  const AppPalette({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.primary,
    required this.dark,
    required this.lightContainer,
    required this.secondary,
    required this.cardGradient,
  });
}

/// مجموعات ألوان هادئة، مع إبقاء ألوان النصوص مستقلة عن السمة.
class AppColors {
  // لون الخلفية الثابت دائماً المريح للعين
  static const Color appBackground = Color(0xFFF6F8F6);
  static const Color cardSurface = Colors.white;
  
  // ألوان النصوص الثابتة دائماً (لا تتأثر بتغير باليت الألوان لضمان راحة القراءة)
  static const Color textPrimary = Color(0xFF1E293B);   // نص داكن واضح
  static const Color textSecondary = Color(0xFF64748B); // نص فرعي رمادي هادئ
  static const Color textMuted = Color(0xFF94A3B8);     // نص خافت للإرشادات

  static const Color borderLight = Color(0xFFE2E8F0);
  static const Color errorRed = Color(0xFFB3261E);

  // مجموعات ألوان هادئة؛ لكل مجموعة معرّف ثابت يُحفظ في الإعدادات.
  static const List<AppPalette> palettes = [
    // 1. الزمردي الصنوبري الأصيل
    AppPalette(
      id: 0,
      nameAr: 'الصنوبري',
      nameEn: 'Misty Pine',
      primary: Color(0xFF1B4332),
      dark: Color(0xFF0F291E),
      lightContainer: Color(0xFFE2EFE7),
      secondary: Color(0xFF2D6A4F),
      cardGradient: [Color(0xFF1B4332), Color(0xFF2D6A4F)],
    ),

    // 2. الأزرق التراثي الهادئ
    AppPalette(
      id: 1,
      nameAr: 'الأزرق التراثي',
      nameEn: 'Heritage Blue',
      primary: Color(0xFF2B4C6F),
      dark: Color(0xFF1B334B),
      lightContainer: Color(0xFFEBF1F7),
      secondary: Color(0xFF4A709C),
      cardGradient: [Color(0xFF2B4C6F), Color(0xFF3F658E)],
    ),

    // 3. العنابي الأندلسي الترابي
    AppPalette(
      id: 2,
      nameAr: 'العنابي',
      nameEn: 'Burgundy',
      primary: Color(0xFF6B2D3A),
      dark: Color(0xFF471C25),
      lightContainer: Color(0xFFF7ECEF),
      secondary: Color(0xFF8C3E4F),
      cardGradient: [Color(0xFF6B2D3A), Color(0xFF8C3E4F)],
    ),

    // الزيتوني الضبابي
    AppPalette(
      id: 4,
      nameAr: 'الزيتوني',
      nameEn: 'Olive',
      primary: Color(0xFF3B5238),
      dark: Color(0xFF253623),
      lightContainer: Color(0xFFEDF3EC),
      secondary: Color(0xFF557351),
      cardGradient: [Color(0xFF3B5238), Color(0xFF557351)],
    ),

    // الفحمي الحجري الوقور
    AppPalette(
      id: 5,
      nameAr: 'الفحمي',
      nameEn: 'Charcoal',
      primary: Color(0xFF334155),
      dark: Color(0xFF1E293B),
      lightContainer: Color(0xFFEEF2F6),
      secondary: Color(0xFF475569),
      cardGradient: [Color(0xFF334155), Color(0xFF475569)],
    ),

    // البنفسجي الغباري — هادئ وغير أزرق
    AppPalette(
      id: 6,
      nameAr: 'البنفسجي الغباري',
      nameEn: 'Dusty Mauve',
      primary: Color(0xFF6F5B6E),
      dark: Color(0xFF493B48),
      lightContainer: Color(0xFFF3EDF2),
      secondary: Color(0xFF917B8D),
      cardGradient: [Color(0xFF6F5B6E), Color(0xFF917B8D)],
    ),

    // الأخضر الحجري — أكثر حياداً من الأخضر الصنوبري
    AppPalette(
      id: 7,
      nameAr: 'الأخضر الحجري',
      nameEn: 'Stone Sage',
      primary: Color(0xFF58685A),
      dark: Color(0xFF39463B),
      lightContainer: Color(0xFFEDF1EC),
      secondary: Color(0xFF7A8A7B),
      cardGradient: [Color(0xFF58685A), Color(0xFF7A8A7B)],
    ),
  ];

  /// ينشئ سمة متكاملة انطلاقًا من لون يختاره المستخدم.
  /// تُشتق الألوان الداكنة والفاتحة والثانوية منه للحفاظ على تناسق عناصر التطبيق.
  static AppPalette createCustomPalette(Color primary) {
    final hsl = HSLColor.fromColor(primary);
    final dark = hsl
        .withLightness((hsl.lightness * .52).clamp(.12, .38).toDouble())
        .withSaturation((hsl.saturation * 1.08).clamp(.18, 1).toDouble())
        .toColor();
    final secondary = hsl
        .withLightness((hsl.lightness + .10).clamp(.22, .78).toDouble())
        .toColor();
    final light = hsl
        .withSaturation((hsl.saturation * .22).clamp(.025, .20).toDouble())
        .withLightness(.94)
        .toColor();

    return AppPalette(
      id: -1,
      nameAr: 'مخصص',
      nameEn: 'Custom',
      primary: primary,
      dark: dark,
      lightContainer: light,
      secondary: secondary,
      cardGradient: [dark, primary],
    );
  }

  /// الاسترجاع حسب معرّف ثابت، حفاظاً على الألوان المحفوظة في الإصدارات السابقة.
  static AppPalette getPalette(int id) =>
      palettes.firstWhere((palette) => palette.id == id, orElse: () => palettes.first);
}
