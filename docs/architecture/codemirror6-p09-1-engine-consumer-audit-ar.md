# إغلاق P09.1 — تدقيق NoteMarkdownEngine ومستهلكي AST

**التاريخ:** 26 ديسمبر 2026  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** [#13](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/pull/13)  
**HEAD الذي اكتمل عليه المسح:** `f33d2d22780643d5ee8e8b7ae6dfc7dd071926f9`  
**الحالة:** COMPLETE — جرد استدعاءات المصدر والاختبارات مكتمل، ولا توجد فجوة مثبتة تتطلب تغيير إنتاجي.

## 1. القرار المعماري

- `NoteMarkdownEngine` يبقى محلل Dart للخدمات الدلالية والقراءة والفهرسة وعمليات النقل/التنظيف.
- `NoteMarkdownDocument` و`NoteMarkdownNode` و`NoteMarkdownReference` كائنات تحليل مؤقتة في الذاكرة؛ لا تمثل صيغة تخزين ولا تستبدل Markdown.
- CodeMirror يملك النص الحي وLezer شجرة المحرر. لا يمر AST من Dart إلى WebView مع كل ضغطة مفتاح، ولا ينشأ Parser/Tree ثالث.
- SQLite `note_pages.content_md` يبقى مصدر التخزين الدائم.
- `NoteMarkdownView` عارض قراءة/Preview فقط، وليس محرر النص الحي.
- لا حذف لـNoteMarkdownEngine أو AST أو NoteMarkdownView أو Quill ضمن P09.1، ولا تغيير في Schema أو ملكية النص أو TextField fallback.

## 2. منهجية الجرد ونطاقه

عند HEAD المذكور أعلاه، جرى:
1. جلب شجرة Git recursive كاملة؛ الشجرة تضمنت 468 عنصراً ولم تكن مقتطعة.
2. حصر وقراءة محتوى كل ملفات Dart في `lib/` و`test/`: **248 ملفاً** (156 إنتاجياً و92 اختبارياً)، على دفعات من GitHub Contents API.
3. مسح المحتوى بحثاً عن أسماء المحرك والوثيقة والعقد والمراجع والعارض، وعن مسارات استيراد ملفات `note_markdown_engine.dart` و`note_markdown_ast.dart` و`note_markdown_renderer.dart`.
4. مراجعة مواضع الاستدعاء المباشر في الملفات التي ظهرت بها المطابقات، وربط مسارات الإنتاج باختبارات الخدمات/الشاشات ذات الصلة.
5. التحقق من شجرة الاختبارات ذات الصلة وسجلات CI. لم يُعتمد GitHub Code Search كوسيلة إثبات لأنه لا يفهرس هذا الفرع في نتائج البحث؛ الجرد هنا مبني على قراءة ملفات المصدر عند SHA محدد.

لم تفشل أي عملية جلب من ملفات Dart الـ248. المسح يثبت الاستدعاءات النصية المباشرة والاستيرادات في ملفات Dart المفحوصة؛ لا يدعي كشف استخدامات خارج Dart أو مولدة وقت التشغيل غير موجودة في المصدر.

## 3. جميع مستهلكي الإنتاج المؤكدين

| الملف | استدعاء/استهلاك المحرك أو AST | الحدث والبيانات |
|---|---|---|
| `lib/features/notes/screens/note_markdown_editor_screen.dart` | `NoteMarkdownEngine.parse`، AST references، و`NoteMarkdownView` | حل Anchor عند تحميل الملاحظة عند الحاجة؛ Preview من النص الحالي عند فتح وضع Preview؛ معاينة محتوى مراجعة محفوظ؛ عرض Preview/المراجعة. لا استدعاء في callback كل حرف في Host/CodeMirror. |
| `lib/features/notes/data/note_reference_index.dart` | المحرك و`NoteMarkdownDocument.references` | إعادة بناء References/Backlinks من Markdown المحفوظ؛ استخراج anchors والروابط الدلالية. |
| `lib/features/notes/data/note_transfer_service.dart` | المحرك و`NoteMarkdownReference` | تحليل Markdown لحصر Attachment IDs أثناء Import/Export وإعادة ربط المعرفات. |
| `lib/features/notes/data/notes_repository.dart` | المحرك و`NoteMarkdownReferenceType` | عمليات القوالب التي تحتاج تحديد/إزالة روابط المرفقات؛ ليست مسار كتابة كل حرف. |
| `lib/features/notes/data/note_attachment_cleanup_service.dart` | المحرك و`NoteMarkdownDocument.references` | تحليل `content_md` الحالي وكل المراجعات المحتفظ بها لتحديد المرفقات المستخدمة، وإعادة تفعيل المحذوف منها منطقياً، ومنع حذف الملفات المشار إليها. |
| `lib/features/notes/widgets/note_reading_view.dart` | المحرك و`NoteMarkdownView` | تحليل الصفحة المضمنة بعد تحميل `page.contentMd` وعرضها للقراءة. |
| `lib/features/notes/markdown/note_markdown_renderer.dart` | تعريف `NoteMarkdownView` واستهلاك AST | تحويل AST إلى Widgets؛ عرض فقط ولا يكتب إلى مصدر Markdown. |

### نتائج الاستبعاد المتعمد

- `lib/features/notes/data/note_export_service.dart` يعتمد على Markdown document codec ومسار التصدير، ولا يستدعي `NoteMarkdownEngine` مباشرة.
- `lib/core/database/notes_search_index.dart` وفهرسة FTS لا تستدعي المحرك؛ هذا مسار بحث مستقل يقع ضمن P09.3.
- `note_attachment_resolver.dart` يحل الملفات/المسارات ولا يعيد تحليل Markdown.
- `NoteMarkdownDocumentCodec` في طبقة editor codec ليس AST ولا محلل Dart؛ تشابه الاسم لا يجعله مستهلكاً لـ`NoteMarkdownEngine`.

## 4. مستهلكو AST وNoteMarkdownView

- AST يُستهلك في renderer، شاشة المحرر، reference index، transfer service، repository template operations، وattachment cleanup service، إضافة إلى reading view.
- `NoteMarkdownView` يُستخدم في Preview ومعاينة المراجعة داخل شاشة المحرر، وفي Note Embed/reading view.
- لا توجد إشارة إلى تسلسل AST في SQLite أو تمريره إلى CodeMirror باعتباره مصدر النص.
- لا توجد مطابقة إضافية لأسماء المحرك/AST/العارض أو مسارات استيرادها في بقية ملفات Dart الـ248 التي جرى مسحها.

## 5. ربط المستهلكين بالاختبارات

| المسار | الاختبار | الحالات | الدليل الوظيفي |
|---|---|---:|---|
| Parser وAST | `test/features/notes/markdown/note_markdown_engine_test.dart` | 24 | Markdown الأساسي والامتدادات والمراجع وأنواع العقد. |
| Parser regression | `test/features/notes/markdown/note_markdown_engine_regression_test.dart` | 10 | نطاقات المصدر، المراجع، التعافي، URI وحالات الحواف. |
| AST renderer | `test/features/notes/markdown/note_markdown_view_test.dart` | 8 | عرض العقد، HTML inert، الروابط، المرفقات وعدم تعديل المصدر. |
| Reference index | `test/features/notes/note_reference_index_test.dart` | 6 | إعادة بناء الفهرس وحل المراجع. |
| Import/Export transfer | `test/features/notes/note_transfer_service_test.dart` | 12 | حفظ المصدر، bundle، استخراج المرفقات وإعادة ربطها. |
| Editor Preview/Anchor/revisions | `test/features/notes/note_markdown_editor_screen_test.dart` | 43 | سلوك الشاشة والمعاينة والحفظ واستعادة المراجعة. |
| Note Embed / reading view | `test/features/notes/widgets/note_reading_view_test.dart` | 10 | عرض المحتوى المقروء والمضمن. |
| Export codec/service | `test/features/notes/note_export_service_test.dart` | 2 | مسار تصدير Markdown المستقل عن المحرك. |
| Attachment resolver | `test/features/notes/note_attachment_resolver_test.dart` | 5 | حل المرفقات ومساراتها. |
| Attachment cleanup (المستهلك الإضافي المكتشف) | `test/features/notes/note_attachment_cleanup_test.dart` | 9 | الاحتفاظ بمرفقات Markdown الحالي والمراجعات؛ حذف غير المشار إليه؛ إعادة التفعيل؛ المراجع المكسورة؛ التكرار؛ الملفات اليتيمة؛ retry؛ symlink؛ حذف الصفحة. |

عدد الحالات أعلاه هو عدد استدعاءات `test/testWidgets` في الملفات، لا عدد مجموعات `group`.

### قرار فجوات الاختبار

لا توجد فجوة وظيفية مثبتة في مستهلك Attachment Cleanup؛ الاختبار التكاملـي الحالي يمر عبر Repository إلى خدمة التنظيف ويغطي تأثير تحليل مراجع Markdown والمراجعات على قرار الحذف. كذلك لا توجد فجوة مثبتة في الخدمات/العارض تستدعي تعديل إنتاجي.

لا يوجد اختبار عدّاد runtime منفصل لعدد مرات `parse` في Host. لكن جرد كل ملفات Dart وفحص جميع مواضع الاستيراد/الاستخدام أظهر أن استدعاءات الشاشة تقع في Anchor/Preview/revision paths، ولا توجد في callback إدخال النص أو Host bridge. لذلك لم نضف dependency injection أو instrumentation إنتاجياً غير مطلوب لاختبار غياب call site يمكن إثباته من المصدر.

## 6. نتائج CI

أُكملت جميع workflows الثلاثة على الكود الإنتاجي نفسه الموجود في HEAD التدقيق (التغييرات اللاحقة كانت توثيقية فقط):

- [Notes consolidated validation — run 51909670909](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670909): Format/Analyze وFlutter suite نجحت؛ السجل يظهر **774 اختبار Flutter ناجحاً**.
- [CodeMirror validation — run 51909670938](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670938): بناء/التحقق من assets، RTL/LTR، Dart analyze واختبارات bridge/lifecycle نجحت؛ **244 اختباراً**.
- [Android APK — run 51909670913](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670913): تحليل واختبارات Flutter وبناء ARM32 Release وQA APKs ورفع artifacts نجحت. خطوة Telegram كانت `skipped` بشرط workflow، وليست فشلاً.

تم فحص Jobs وSteps وسجلات هذه التشغيلات. لا توجد عملية CI معلقة على HEAD المصدر الذي تمت مراجعته. لم تُشغّل workflows جديدة للـcommits التوثيقية لأن path filters لا تتضمن ملف التدقيق.

## 7. خلاصة الإغلاق

**P09.1 = COMPLETE.** جرى مسح كل ملفات Dart الـ248 عند SHA ثابت، وحُدد مستهلك إضافي كان ناقصاً في الجرد السابق وهو `NoteAttachmentCleanupService`، ثم رُبط باختباره التكاملـي ذي الحالات التسع. لا توجد فجوة وظيفية مثبتة تتطلب تغييراً في كود الإنتاج أو قاعدة البيانات.

هذا الإغلاق يخص P09.1 فقط؛ لا يعني إغلاق P09 كاملة، ولا يغير نطاق P09.2 أو P09.3. يمكن الآن الانتقال إلى P09.2 وفق ترتيب الخطة.
