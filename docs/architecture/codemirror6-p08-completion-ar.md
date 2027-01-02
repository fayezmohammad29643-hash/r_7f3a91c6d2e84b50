# سجل إغلاق الحزمة P08 — Autosave وRepository وDirty State

**تاريخ التوثيق:** 26 ديسمبر 2026  
**الخطة المرجعية:** `docs/architecture/codemirror6-roadmap-v3-ar.md`  
**الدليل التنفيذي:** `docs/architecture/codemirror6-roadmap-v3-1-execution-details-ar.md`  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13 — مفتوح، Draft، وغير مدموج.  
**HEAD الذي اجتاز التحقق قبل هذا التوثيق:** `7607599de6fd49bd82d2b54d3b3511e4ef08b997`

## القرار

تُسجّل P08 مكتملة على مستوى التنفيذ واختبارات CI، بعد إغلاق P07 بقرار المالك المعتمد لتعديل نطاق اختبارات حدود عملية Android. هذا الإغلاق لا يعني تغيير محرر الإنتاج الافتراضي: يظل TextField مسار الإنتاج الحالي والرجوع، ويظل CodeMirror خلف مسار Host الاختياري. كما لا يتضمن هذا العمل تغيير Schema أو صيغة التخزين أو حذف أي مكوّن Legacy.

## مراجعة وحدات P08

| الوحدة | ما تم التحقق منه في التنفيذ | الحالة |
|---|---|---|
| P08.1 — Editor/Repository Adapter | تسليم Accepted Mirror إلى طبقة الحفظ مع التحقق من Document ID وSession ID وRevision؛ لا يُعامل النص غير المقبول كنسخة صالحة للحفظ. | مكتملة |
| P08.2 — Autosave Coordinator | Debounce وMaxWait، تسلسل عمليات الحفظ، منع الحفظ المتزامن، Retry للأخطاء القابلة لإعادة المحاولة، وتنسيق Flush. | مكتملة |
| P08.3 — Repository Persistence | `NotesRepository.saveMarkdownContent` مع optimistic concurrency و`content_version`؛ SQLite و`content_md` يظلان مصدر التخزين الدائم. | مكتملة |
| P08.4 — Revision Save/Restore | حفظ `note_revisions.content_md` والاستعادة مع فحص الإصدار لتجنب استبدال محتوى أحدث بصمت. | مكتملة |
| P08.5 — Close Protection and Dirty State | حماية Pop/Close من Dirty أو Saving، وإبقاء المحرر مفتوحاً عند تعارض الإصدار، وإظهار تعارض Repository بوضوح، ومنع إعادة محاولة تلقائية بمحتوى محلي قديم. | مكتملة |

لم يظهر في مراجعة P08.1–P08.4 نقص تنفيذي يستلزم إعادة بناء وحدة منها ضمن نطاق P08. تبقى إعادة التحقق من تكافؤ خدمات Observant خارج هذه الحزمة ضمن P09، ولا تُعد نقصاً في P08.

## تفاصيل إغلاق P08.5

التغييرات البرمجية في:
- `lib/features/notes/screens/note_markdown_editor_screen.dart`
- `test/features/notes/note_markdown_editor_screen_test.dart`

تجمع حالة Dirty الآن تغييرات الشاشة وحالة Coordinator (`isDirty` و`isSaving`). لا يسمح مسار Pop بالخروج بينما يوجد حفظ جارٍ أو تغييرات غير محفوظة أو تعارض غير محلول. عند `NoteContentConflictException` تعرض الشاشة حالة تعارض إصدار واضحة، وتحافظ على النص المحلي داخل المحرر، ولا تعيد جدولة حفظ نسخة قديمة فوق نسخة Repository الأحدث.

أضيف اختبار Widget بعنوان:
`surfaces a Repository version conflict and never retries stale local content`

ويغطي تحديث Repository خارجياً من الإصدار 1 إلى 2، ومحاولة حفظ نص محلي قديم، وإظهار التعارض، وعدم المساس بالمحتوى الأحدث، والاحتفاظ بالنص المحلي، ومنع إعادة المحاولة التلقائية والخروج من الشاشة أثناء التعارض.

## تحقق GitHub Actions

بعد آخر تعديل برمجي، اجتازت جميع Workflows الثلاثة على SHA `7607599de6fd49bd82d2b54d3b3511e4ef08b997`:

| Workflow | Run ID | النتيجة | التحقق من Job/Steps |
|---|---:|---|---|
| CodeMirror 6 spike validation | 51905997134 | Success | بناء حزمة الأصول والتحقق من سلامتها، RTL/LTR والبروتوكول، Dart format/analyze، واختبارات Bridge/Revision/Lifecycle/Host؛ كل الخطوات المنفذة نجحت. |
| Observant Notes — consolidated validation | 51905997177 | Success | تنسيق Phase 8، تحليل Flutter الكامل، P02.3 fixtures/percentiles، ومجموعة Flutter tests الكاملة؛ كل الخطوات نجحت. |
| Build Observant APK | 51905997142 | Success | التحليل والاختبارات وبوابة الجودة وبناء ARM32 Release وTextField baseline وRenderer QA وFeature-Flag QA وP07 SQLite/Autosave QA ورفع Artifacts؛ جميع الخطوات نجحت. |

خطوة إرسال APK إلى Telegram كانت **Skipped** وفق شرط الـworkflow، وليست فشلاً في البناء أو رفع Artifacts.

## حدود الإثبات

- نتائج CI تثبت نجاح الخطوات والاختبارات والبناء كما نُفذت في GitHub Actions؛ ولا تعادل اختباراً ميدانياً مستقلاً على جميع الأجهزة أو لوحات المفاتيح.
- لا يُسجل هنا أي اختبار جهاز فعلي جديد لـP08.5؛ قبول سلوك الواجهة على جهاز فعلي يبقى ضمن مصفوفة قبول المنتج عند الحاجة.
- لا يتضمن الإغلاق ادعاء أن CodeMirror أصبح المحرر الافتراضي.
- لا يتضمن الإغلاق حذف Quill أو `NoteMarkdownEngine` أو AST أو `NoteMarkdownView`.
- لا يتضمن الإغلاق تغيير SQLite Schema أو ملكية `content_md`.

## بوابة الانتقال

P08 مغلقة تنفيذياً واختبارياً، ويمكن الانتقال إلى P09 وفق خطة الاعتماديات. تبقى P09 مسؤولة عن تكافؤ خدمات Observant (المراجع والبحث والمرفقات والتصدير والاستيراد وعرض القراءة)، ولا يجوز اعتبار إغلاق P08 دليلاً على اكتمال P09 أو P10–P15.

## Commits التنفيذ ذات الصلة

- `6fd2d4ddec366abbab1fe9acdee943b2dcfacb90` — حماية مسار الإغلاق من Dirty والحفظ المتعارض.
- `2a6c1d103029ae62d022c3e191c9e6b6adbdd8a3` — اختبار حماية الإغلاق عند تعارض Repository.
- `7607599de6fd49bd82d2b54d3b3511e4ef08b997` — تنسيق Dart النهائي.

