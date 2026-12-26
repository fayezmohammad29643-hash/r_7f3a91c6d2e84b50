# تدقيق P09.1 — NoteMarkdownEngine ومستهلكو AST

**التاريخ:** 26 ديسمبر 2026  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13  
**HEAD عند بدء التدقيق:** `c9bf8fc52c7065388f77af372ba11a586a759335`  
**الحالة:** IN PROGRESS — جرد أولي موثق، وليس إغلاقاً للوحدة.

## القرار المعماري

- `NoteMarkdownEngine` يبقى محلل Dart للخدمات الدلالية والقراءة والفهرسة والتصدير/الاستيراد.
- `NoteMarkdownDocument` و`NoteMarkdownNode` و`NoteMarkdownReference` نتائج تحليل مؤقتة في الذاكرة؛ لا تمثل صيغة تخزين ولا تستبدل Markdown.
- CodeMirror يملك النص الحي وLezer يملك Syntax Tree داخل المحرر. لا يُمرر AST من Dart إلى WebView لكل ضغطة مفتاح، ولا ينشأ Parser/Tree ثالث.
- SQLite `note_pages.content_md` يبقى المصدر الدائم. لا تعديل في Schema أو ملكية النص أو مسار TextField fallback.
- لا حذف لـNoteMarkdownEngine أو AST أو NoteMarkdownView أو Quill ضمن P09.1.

## المستهلكون المؤكدون في الملفات التي فُحصت

| المستهلك | المسار | الغرض وتوقيت التحليل |
|---|---|---|
| محرر الملاحظة | `lib/features/notes/screens/note_markdown_editor_screen.dart` | تحليل النص المحفوظ فقط عند فتح الملاحظة للانتقال إلى Anchor؛ وتحليل `_body.text` عند عرض Preview. سطح Host/CodeMirror لا يستخدم المحرك لتحرير كل حرف. |
| فهرس المراجع | `lib/features/notes/data/note_reference_index.dart` | تحليل Markdown المقروء من SQLite أثناء إعادة بناء References/Backlinks، بما فيها استخراج Anchors وحل أنواع مراجع Observant. |
| مستودع الملاحظات | `lib/features/notes/data/notes_repository.dart` | تحليل Markdown في عمليات القوالب لإزالة/تحديد مراجع المرفقات؛ ليس مسار إدخال النص الحي. |
| نقل الملاحظات | `lib/features/notes/data/note_transfer_service.dart` | تحليل Markdown لاستخراج Attachment IDs أثناء تصدير/استيراد الحزم وإعادة ربط المعرفات؛ لا يحول DOM إلى مصدر. |
| عرض الملاحظة المضمنة | `lib/features/notes/widgets/note_reading_view.dart` | تحليل محتوى الملاحظة المستهدفة بعد تحميلها ثم تمرير الوثيقة إلى عارض القراءة. |

## مستهلكو AST/العرض المؤكدون

- `lib/features/notes/markdown/note_markdown_renderer.dart`: `NoteMarkdownView` عارض Flutter للقراءة، ويقبل callbacks محددة للمراجع والمرفقات. لا يكتب إلى المصدر.
- `note_markdown_editor_screen.dart`: يستخدم `NoteMarkdownView` في وضع Preview وفي معاينة النسخ/المراجعات؛ ليس بديلاً عن CodeMirror.
- `note_reading_view.dart`: يعرض محتوى Note Embed بعد جلب الصفحة وتحليل Markdown.
- `note_reference_index.dart` و`note_transfer_service.dart`: يستهلكان `NoteMarkdownDocument.references` لاستخراج المعنى الدلالي ومعرفات المرفقات.
- `note_markdown_ast.dart` يصرح صراحة بأن الكائنات مؤقتة ولا تُسلسل إلى SQLite.

## حدود المسار الحرج

المواضع التي تمت معاينتها لاستدعاء `parse` هي:
- Anchor resolution بعد تحميل الصفحة من Repository.
- `_previewView()` عند طلب وضع Preview.
- إعادة بناء فهرس References انطلاقاً من `content_md`.
- عمليات القوالب وعمليات Import/Export التي تحتاج تحليل المراجع.
- تحميل محتوى Note Embed للقراءة.

لم يظهر في هذه المسارات استدعاء للمحرك من callback كل حرف في وضع Host. هذا استنتاج من call sites المفحوصة، وليس ادعاء اكتمال بحث آلي شامل لكل المستودع.

## الاختبارات الموجودة ذات الصلة

| الاختبار | التغطية الظاهرة |
|---|---|
| `test/features/notes/markdown/note_markdown_engine_test.dart` | 28 test/group entries؛ CommonMark/GFM وامتدادات Observant والمراجع والسلامة والحفاظ على المصدر. |
| `test/features/notes/markdown/note_markdown_engine_regression_test.dart` | 13 entries؛ هوية المراجع ونطاقات المصدر والتعافي والتشخيص وسلامة URI. |
| `test/features/notes/note_reference_index_test.dart` | 7 entries؛ استخراج المراجع وحل الروابط وإعادة الفهرسة. |
| `test/features/notes/note_transfer_service_test.dart` | 13 entries؛ Markdown exact-source round-trip، bundle وrebind للمرفقات وحالات الرفض. |
| `test/features/notes/markdown/note_markdown_view_test.dart` | 8 Widget tests؛ عدم تغيير المصدر، HTML inert، الروابط المعتمدة، المرفقات وNote Embeds. |

على HEAD التدقيق `c9bf8fc52c7065388f77af372ba11a586a759335`:
- CodeMirror validation run `51908668852`: Success.
- Notes consolidated validation run `51908668840`: Success.
- Android APK run `51908668856`: كان قيد التنفيذ عند إعداد هذا التدقيق؛ لا يسجل هنا كنجاح مكتمل.

## ما لم يُغلق بعد

1. يلزم استكمال حصر المستهلكين على مستوى المستودع ومراجعة كل import/call site لـ`NoteMarkdownEngine` و`NoteMarkdownAst` و`NoteMarkdownView`، بما فيها المستهلكون غير المباشرين.
2. يلزم ربط كل مستهلك باختبار تكافؤ محدد وبيان ما إذا كان يعمل على Saved Snapshot أو طلب قراءة/خدمة.
3. الاختبارات الحالية تثبت سلوك المحرك والخدمات كلٌّ على حدة؛ لا تثبت وحدها تكافؤاً شاملاً بين كل نتائج الخدمات قبل/بعد مسار CodeMirror.
4. لا تُعلن P09.1 مكتملة قبل إغلاق هذه الفجوات وتوثيق الدليل النهائي.

**النتيجة الحالية:** لا يوجد مبرر لحذف المحرك أو AST أو عارض القراءة. الاستخدامات التي تمت معاينتها متوافقة مبدئياً مع إبقاء التحليل الكامل خارج مسار CodeMirror لكل حرف. هذا تدقيق مرحلي، وليس إعلان تكافؤ P09 أو إغلاقها.
