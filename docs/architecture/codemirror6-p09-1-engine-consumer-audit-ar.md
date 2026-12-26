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
| `test/features/notes/markdown/note_markdown_engine_test.dart` | 24 test cases؛ CommonMark/GFM وامتدادات Observant والمراجع والسلامة والحفاظ على المصدر. |
| `test/features/notes/markdown/note_markdown_engine_regression_test.dart` | 10 test cases؛ هوية المراجع ونطاقات المصدر والتعافي والتشخيص وسلامة URI. |
| `test/features/notes/note_reference_index_test.dart` | 6 test cases؛ استخراج المراجع وحل الروابط وإعادة الفهرسة. |
| `test/features/notes/note_transfer_service_test.dart` | 12 test cases؛ Markdown exact-source round-trip، bundle وrebind للمرفقات وحالات الرفض. |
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


## تحديث التدقيق الموسع — 26 ديسمبر 2026

**HEAD المراجع:** `0126dfbf3341d092bef82d276f1f2b26027615e5`

### نتائج فحص الاستدعاءات

تم فحص شجرة Git الكاملة عند هذا الـHEAD (370 ملفاً، دون اقتطاع)، ثم فحص ملفات التنفيذ والاختبارات المرتبطة مباشرة بالمحرك. الاستدعاءات المباشرة التي تم تأكيدها:

| الملف | موضع الاستخدام | الحدث الذي يطلق التحليل | بيانات الإدخال |
|---|---|---|---|
| `note_markdown_editor_screen.dart` | تحميل الصفحة، حل Anchor | فقط إذا طُلب Anchor ابتدائي | `_savedBody` المحمّل من Repository |
| `note_markdown_editor_screen.dart` | `_previewView()` | بناء وضع Preview | `_body.text` عند عرض Preview |
| `note_markdown_editor_screen.dart` | معاينة استعادة المراجعة | فتح حوار المراجعة | `selected.contentMd` من سجل المراجعة |
| `note_reference_index.dart` | إعادة بناء References | طلب فهرسة مشتق/إعادة فهرسة | محتوى الصفحة المحفوظ |
| `note_transfer_service.dart` | استخراج مراجع المرفقات | Import/Export bundle | Markdown المنقول |
| `notes_repository.dart` | قوالب الملاحظات | إنشاء/تطبيق/إزالة روابط المرفقات في القالب | Markdown القالب |
| `note_reading_view.dart` | تحميل Note Embed | تحميل الصفحة المضمنة أو تغير target page id | `page.contentMd` المحفوظ |

لم يظهر استدعاء للمحرك داخل callback تغيير النص في `NoteMarkdownEditorScreen` أو داخل مسار Host/CodeMirror. سطح Host يمرر القياسات/العرض إلى `NoteEditorHost`؛ ولا يستدعي `_engine.parse`. لذلك لا يوجد دليل على إعادة تحليل Dart الكامل لكل ضغطة مفتاح.

### مستهلكو AST وNoteMarkdownView

- AST types مستهلكة في `note_markdown_renderer.dart` (تحويل AST إلى Widgets)، `note_markdown_editor_screen.dart` (المراجع والمعاينات)، `note_reference_index.dart`، `note_transfer_service.dart`، `notes_repository.dart`، و`note_reading_view.dart`.
- `NoteMarkdownView` مستخدم كعارض قراءة في وضع Preview ومعاينة المراجعة داخل شاشة المحرر، وفي عرض Note Embed. لا يمثل محرر النص الحي ولا ينافس CodeMirror على ملكية المصدر.
- `note_export_service.dart` لا يستدعي المحرك؛ يستخدم Markdown codec/خدمات التصدير. و`notes_search_index.dart` لا يستدعي `NoteMarkdownEngine`؛ فهرسة النص والبحث FTS مسار مستقل ضمن P09.3.

### مطابقة الاختبارات الحالية

أعداد الاختبارات التي قرئت فعلياً من ملفات الاختبار (عدد استدعاءات `test/testWidgets`، وليس عدد مجموعات group):

| الاختبار | عدد الحالات | ما يغطيه |
|---|---:|---|
| `note_markdown_engine_test.dart` | 24 | التحليل الأساسي وامتدادات Markdown والمراجع |
| `note_markdown_engine_regression_test.dart` | 10 | نطاقات المصدر، المراجع، التعافي وحالات الحواف |
| `note_markdown_view_test.dart` | 8 | عرض AST وHTML inert والروابط والمرفقات |
| `note_reference_index_test.dart` | 6 | إعادة بناء المراجع والفهرسة المشتقة |
| `note_transfer_service_test.dart` | 12 | Import/Export واستخراج وإعادة ربط المرفقات |
| `note_markdown_editor_screen_test.dart` | 43 | Anchor/Preview وتكامل الشاشة والحفظ/الاستعادة |
| `note_reading_view_test.dart` | 10 | القراءة والمحتوى المضمن |
| `note_export_service_test.dart` | 2 | تصدير Markdown |
| `note_attachment_resolver_test.dart` | 5 | حل المرفقات |
 
لم تُظهر الملفات المقروءة فشلاً وظيفياً قائماً يستدعي تعديل إنتاجي. ولا يوجد اختبار حقن/عداد للمحرك يثبت مباشرة عدد مرات `parse` في مسار Host؛ إثبات عدم وجود تحليل لكل keystroke هنا مبني على مراجعة مواضع الاستدعاء في الشاشة، وليس على اختبار runtime مخصص. لا نضيف abstraction اختبارية أو تغييراً إنتاجياً لمجرد فرض اختبار شكلي.

### CI على HEAD الحالي

تم التحقق من اكتمال جميع workflows الثلاثة على SHA الدقيق أعلاه:

- Notes consolidated validation — run [51909670909](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670909): Format/Analyze وFlutter test suite نجحت؛ السجل يظهر `774` اختبار Flutter ناجحاً.
- CodeMirror validation — run [51909670938](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670938): بناء الأصول والتحقق منها وRTL/LTR وتحليل Dart و`244` اختباراً نجحت.
- Android APK — run [51909670913](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51909670913): تحليل واختبارات Flutter وبناء ARM32 Release وQA APKs ورفع artifacts نجح. خطوة Telegram كانت `skipped` بشرط الفرع، وليست فشلاً.
- Runs السابقة على HEAD الأقدم، بما فيها Android run `51908668856`، اكتملت أيضاً بنجاح؛ لم تعد قيد التنفيذ.

### حدود الإغلاق

هذا الفحص وسّع الجرد إلى شجرة Git الكاملة وفحص ملفات المستهلكين المعروفة، لكنه لم ينتج مسحاً آلياً شاملاً لكل 248 ملف Dart (156 في lib و92 في test) لأن Code Search في GitHub لم يعطِ نتائج لهذا الفرع. لذلك لا نصفه بأنه إثبات آلي شامل لكل import أو استدعاء انعكاسي/غير مباشر.

**الحالة تبقى IN PROGRESS:** لا توجد فجوة وظيفية مكشوفة تستلزم تغيير كود أو اختبار إضافي الآن، وCI أخضر على HEAD الحالي. لكن يلزم إكمال مسح الاستدعاءات الآلي/الشامل قبل إغلاق P09.1 رسمياً. لا يبدأ P09.2 قبل ذلك. لا تغيير في الإنتاج أو SQLite، ولا حذف لأي محرك/AST/عارض.
