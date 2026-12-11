// ============================================================================
// FILE: lib/features/quran/models/quranpedia_tafsir_book.dart
// Description: نموذج وبيانات كتب التفسير المعتمدة من Quranpedia لتصفحها أوفلاين
// مع حصر القائمة في الكتب الخمسة المعتمدة وتطهير الحشو الزائد لتوفير موارد الجهاز
// ============================================================================

class QuranpediaTafsirBook {
  final int id;
  final String name;
  final bool isBuiltIn;

  const QuranpediaTafsirBook({
    required this.id,
    required this.name,
    this.isBuiltIn = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'isBuiltIn': isBuiltIn,
    };
  }

  factory QuranpediaTafsirBook.fromMap(Map<String, dynamic> map) {
    return QuranpediaTafsirBook(
      id: (map['id'] as num).toInt(),
      name: map['name'] as String? ?? '',
      isBuiltIn: map['isBuiltIn'] as bool? ?? false,
    );
  }

  /// البحث عن كتاب بواسطة معرّفه
  static QuranpediaTafsirBook? findById(int id) {
    return allBooks.where((b) => b.id == id).firstOrNull;
  }

  // --------------------------------------------------------------------------
  // القائمة المعتمدة المحصورة في الكتب الخمسة المختارة فقط
  // --------------------------------------------------------------------------
  static const List<QuranpediaTafsirBook> allBooks = [
    // 1. تفسير السعدي (المدمج محلياً في أصول التطبيق)
    QuranpediaTafsirBook(id: 3, name: 'تيسير الكريم الرحمن', isBuiltIn: true),

    // 2. التفسير الميسر (مجمع الملك فهد لطباعة المصحف الشريف)
    QuranpediaTafsirBook(id: 2012, name: 'التفسير الميسر'),

    // 3. المختصر في تفسير القرآن الكريم (مركز تفسير للدراسات القرآنية)
    QuranpediaTafsirBook(id: 2003, name: 'المختصر في تفسير القرآن الكريم'),

    // 4. المنتخب في تفسير القرآن الكريم (المجلس الأعلى للشؤون الإسلامية)
    QuranpediaTafsirBook(id: 10, name: 'المنتخب في تفسير القرآن الكريم'),

    // 5. الوجيز في تفسير الكتاب العزيز (للإمام الواحدي)
    QuranpediaTafsirBook(id: 72, name: 'الوجيز في تفسير الكتاب العزيز'),
  ];
}
