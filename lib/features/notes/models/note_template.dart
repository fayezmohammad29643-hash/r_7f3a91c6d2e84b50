/// Reusable Markdown source plus independent page metadata.
class NoteTemplate {
  final String id, name, title;
  final String? summary;

  /// Human-readable template description. The persisted summary_template
  /// value doubles as its descriptive text while preserving page summary
  /// metadata when a page is instantiated from the template.
  String? get description => summary;

  final String contentMd;
  final DateTime createdAt, updatedAt;

  const NoteTemplate({
    required this.id,
    required this.name,
    required this.title,
    this.summary,
    required this.contentMd,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'title_template': title,
    'summary_template': summary,
    'content_md': contentMd,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory NoteTemplate.fromMap(Map<String, Object?> map) => NoteTemplate(
    id: map['id']?.toString() ?? '',
    name: map['name']?.toString() ?? '',
    title: map['title_template']?.toString() ?? '',
    summary: map['summary_template']?.toString(),
    contentMd: map['content_md']?.toString() ?? '',
    createdAt:
        DateTime.tryParse(map['created_at']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    updatedAt:
        DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// Built-in starting points. Their content is Markdown from the outset.
class NoteTemplatePreset {
  final String id, nameAr, nameEn, titleAr, titleEn;
  final String? summaryAr, summaryEn;
  final List<(String type, String textAr, String textEn, int level)> _sections;

  const NoteTemplatePreset({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.titleAr,
    required this.titleEn,
    this.summaryAr,
    this.summaryEn,
    required List<(String, String, String, int)> sections,
  }) : _sections = sections;

  String name(bool ar) => ar ? nameAr : nameEn;
  String title(bool ar) => ar ? titleAr : titleEn;
  String? summary(bool ar) => ar ? summaryAr : summaryEn;

  String buildMarkdown(bool ar) {
    final out = StringBuffer();
    for (final section in _sections) {
      final value = ar ? section.$2 : section.$3;
      switch (section.$1) {
        case 'heading':
          out.write(List<String>.filled(section.$4, '#').join());
          out.writeln(' $value');
          break;
        case 'bullet':
          out.writeln('- $value');
          break;
        case 'numbered':
          out.writeln('1. $value');
          break;
        case 'checklist':
          out.writeln('- [ ] $value');
          break;
        case 'quote':
          out.writeln('> $value');
          break;
        default:
          out.writeln(value);
          break;
      }
      out.writeln();
    }
    return out.toString().trimRight();
  }

  static const List<NoteTemplatePreset> all = [
    NoteTemplatePreset(
      id: 'daily',
      nameAr: 'ملاحظة يومية',
      nameEn: 'Daily note',
      titleAr: 'مدخلة يومية',
      titleEn: 'Daily entry',
      sections: [
        ('heading', 'أحداث اليوم', 'Today', 2),
        ('paragraph', 'ماذا حدث اليوم؟', 'What happened today?', 0),
        ('heading', 'أفكار وتأملات', 'Thoughts and reflections', 2),
        (
          'paragraph',
          'ما الفكرة التي أريد الاحتفاظ بها؟',
          'What idea do I want to remember?',
          0,
        ),
        ('heading', 'شيء أقدّره', 'Something I appreciate', 2),
        ('paragraph', 'اكتب هنا...', 'Write here...', 0),
      ],
    ),
    NoteTemplatePreset(
      id: 'meeting',
      nameAr: 'ملاحظات اجتماع',
      nameEn: 'Meeting notes',
      titleAr: 'اجتماع جديد',
      titleEn: 'New meeting',
      sections: [
        ('heading', 'الحضور والهدف', 'Attendees and goal', 2),
        (
          'paragraph',
          'التاريخ، الحضور، وهدف الاجتماع...',
          'Date, attendees, and meeting goal...',
          0,
        ),
        ('heading', 'النقاط الرئيسية', 'Key points', 2),
        ('bullet', 'نقطة رئيسية', 'Key point', 0),
        ('heading', 'القرارات والخطوات التالية', 'Decisions and next steps', 2),
        ('checklist', 'خطوة مطلوبة', 'Action item', 0),
      ],
    ),
    NoteTemplatePreset(
      id: 'book',
      nameAr: 'ملخص كتاب',
      nameEn: 'Book summary',
      titleAr: 'ملخص كتاب',
      titleEn: 'Book summary',
      sections: [
        ('heading', 'الفكرة الرئيسية', 'Main idea', 2),
        (
          'paragraph',
          'ما الفكرة الأساسية للكتاب؟',
          'What is the central idea of the book?',
          0,
        ),
        ('heading', 'أفكار أريد تذكرها', 'Ideas to remember', 2),
        ('bullet', 'فكرة مهمة', 'Important idea', 0),
        ('heading', 'اقتباس مميز', 'Memorable quote', 2),
        ('quote', 'اكتب الاقتباس هنا...', 'Write the quote here...', 0),
      ],
    ),
    NoteTemplatePreset(
      id: 'study',
      nameAr: 'ملاحظات دراسة',
      nameEn: 'Study notes',
      titleAr: 'ملاحظات دراسة',
      titleEn: 'Study notes',
      sections: [
        ('heading', 'المفهوم', 'Concept', 2),
        (
          'paragraph',
          'اشرح المفهوم بأسلوبك...',
          'Explain the concept in your own words...',
          0,
        ),
        ('heading', 'نقاط مهمة', 'Important points', 2),
        ('bullet', 'نقطة مهمة', 'Important point', 0),
        ('heading', 'أسئلة للمراجعة', 'Review questions', 2),
        ('checklist', 'سؤال للمراجعة', 'Review question', 0),
      ],
    ),
    NoteTemplatePreset(
      id: 'project',
      nameAr: 'تخطيط مشروع',
      nameEn: 'Project plan',
      titleAr: 'مشروع جديد',
      titleEn: 'New project',
      sections: [
        ('heading', 'الهدف', 'Goal', 2),
        ('paragraph', 'ما الذي أريد تحقيقه؟', 'What do I want to achieve?', 0),
        ('heading', 'المهام والخطوات', 'Tasks and steps', 2),
        ('checklist', 'خطوة أولى', 'First step', 0),
        ('heading', 'ملاحظات إضافية', 'Additional notes', 2),
        ('paragraph', 'اكتب أي تفاصيل أخرى...', 'Add any other details...', 0),
      ],
    ),
    NoteTemplatePreset(
      id: 'quick',
      nameAr: 'فكرة سريعة',
      nameEn: 'Quick idea',
      titleAr: '',
      titleEn: '',
      sections: [('paragraph', '', '', 0)],
    ),
  ];
}
