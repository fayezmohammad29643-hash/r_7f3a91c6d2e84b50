/// نموذج بيانات الذكر محصن بالكامل ضد أخطاء تحويل الأنواع (Type-Safe Model)
class DhikrItem {
  final String category;
  final String categoryEn;
  final String zekr;
  final String translation;
  final String description;
  final String descriptionEn;
  final int count;
  final String reference;
  final String referenceEn;
  final String search;
  final String searchEn;

  const DhikrItem({
    required this.category,
    required this.categoryEn,
    required this.zekr,
    required this.translation,
    required this.description,
    required this.descriptionEn,
    required this.count,
    required this.reference,
    required this.referenceEn,
    required this.search,
    required this.searchEn,
  });

  factory DhikrItem.fromJson(Map<String, dynamic> json) {
    // 1. تحصين قراءة وتحديد العداد لمنع أي انهيار عند وجود قيم سالبة أو نصوص
    int parsedCount = 1;
    final rawCount = json['count'];
    if (rawCount is num) {
      parsedCount = rawCount.toInt() > 0 ? rawCount.toInt() : 1;
    } else if (rawCount is String && rawCount.trim().isNotEmpty) {
      parsedCount = int.tryParse(rawCount.trim()) ?? 1;
      if (parsedCount <= 0) parsedCount = 1;
    }

    // 2. قراءة النصوص بأمان تام عبر toString() لتفادي TypeError إذا كانت الحقول أرقاماً أو كائنات
    return DhikrItem(
      category: json['category']?.toString().trim() ?? '',
      categoryEn: json['category_en']?.toString().trim() ?? '',
      zekr: json['zekr']?.toString().trim() ?? '',
      translation: json['translation']?.toString().trim() ?? '',
      description: json['description']?.toString().trim() ?? '',
      descriptionEn: json['description_en']?.toString().trim() ?? '',
      count: parsedCount,
      reference: json['reference']?.toString().trim() ?? '',
      referenceEn: json['reference_en']?.toString().trim() ?? '',
      search: json['search']?.toString().trim() ?? '',
      searchEn: json['search_en']?.toString().trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'category': category,
      'category_en': categoryEn,
      'zekr': zekr,
      'translation': translation,
      'description': description,
      'description_en': descriptionEn,
      'count': count,
      'reference': reference,
      'reference_en': referenceEn,
      'search': search,
      'search_en': searchEn,
    };
  }
}
