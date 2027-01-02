# P09.3 — تدقيق وإغلاق Search Indexing

**الحالة:** COMPLETE — AUTOMATED VALIDATION PASSED  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13 — Open / Draft  
**رأس كود التنفيذ الذي اجتاز CI:** `7bdd6cb306c1713ff9b9d171f78cf32dfce54a3b`

## القرار المعماري

البحث العام في مكتبة الملاحظات خدمة Dart/SQLite، وليس امتداداً لمحرر CodeMirror. يبقى `note_pages.content_md` مصدر المحتوى الدائم، وتبقى `NotesSearchIndex` إسقاط FTS5 مشتقاً قابلاً لإعادة البناء. لا يوجد فهرس بحث ثانٍ داخل Flutter Widgets أو JavaScript أو Lezer.

- `NotesSearchIndex` ينشئ FTS5 projection بالأعمدة `page_id` و`title` و`summary` و`body`. `page_id` غير مفهرس نصياً.
- الجسم المفهرس مصدره Markdown الكامل في `content_md`، مع `properties_json`، وبيانات alias/property من `note_links`، وأسماء الملفات وMIME للمرفقات غير المحذوفة منطقياً.
- Tokenizer الحالي هو `unicode61 remove_diacritics 2`. أوزان BM25 في الاستعلام تعطي العنوان وزناً أعلى من الملخص والجسم.
- البحث يظل في `NotesRepository.searchPageEntries` ويعيد صفحات نشطة فقط؛ الصفحات المؤرشفة أو في سلة المحذوفات لا تظهر في البحث العام. يمكن تضييق البحث إلى قسم محدد.
- لا يُبحث في Widgets المعروضة أو DOM أو نافذة Viewport؛ البحث على المصدر والحقول المفهرسة فقط.

## دورة حياة الإسقاط والاتساق

1. Triggers تضع حالة `search` في `note_index_state` على `pending` عند تغيّر العنوان أو الملخص أو Markdown أو الخصائص أو alias/property أو المرفقات ذات الصلة.
2. تعديلات الدفعات تستخدم `note_search_index_batch` لتأجيل إعادة البناء إلى نهاية الدفعة وتجنب إعادة الفهرسة لكل تعديل وسيط.
3. إعادة بناء الصفحة تقرأ المصدر وتستبدل صف FTS وحالة `indexed` داخل معاملة واحدة؛ وتُسجل `source_content_version` التي بُني عليها الإسقاط.
4. `isFullyCurrent` يتحقق من وجود الإسقاط وحداثة حالة كل صفحة بالنسبة إلى `content_version`. لا يستخدم البحث FTS إذا كانت هناك صفحة pending أو stale.
5. `rebuildPending` يعالج دفعة محدودة، ويمكن إعادة تشغيله بأمان. أخطاء FTS لها retry backoff/circuit persisted، ولا تمنع حفظ Markdown.
6. عند تعذر FTS5 أو فشل MATCH أو وجود إسقاط غير جاهز، ينتقل Repository إلى literal `instr()` fallback على العنوان والملخص وMarkdown والـaliases/properties وأسماء/MIME المرفقات. فشل الفهرس لا يغيّر المصدر الدائم.

**حدود fallback:** هذا المسار يحافظ على البحث الحرفي الآمن دون تفسير مدخل المستخدم كـSQL أو LIKE wildcard. لكنه ليس وعداً بتطابق كل قواعد tokenizer في FTS5؛ خصوصاً تطبيع التشكيل/diacritics وUnicode case folding قد يختلف باختلاف SQLite. لا تُصنف نتيجة fallback على أنها مكافئة دلالياً لكل سلوك FTS5.

## عقد نتيجة البحث والتنقل إلى المحرر

- `NotePageCollectionEntry` يحمل `page` و`sourceRangeStart` و`sourceRangeEnd` و`sourceContentVersion`.
- النطاق هو UTF-16 offsets داخل `page.contentMd`، ويُرفق فقط عند وجود تطابق حرفي في جسم Markdown. التطابق في العنوان/الملخص وحدهما لا ينتج نطاقاً وهمياً في الجسم.
- `NotesExploreScreen` يعيد جلب الصفحة والقسم قبل فتح النتيجة، ويرفض الصفحة المحذوفة أو المؤرشفة أو القسم المؤرشف.
- إذا اختلفت نسخة الصفحة الحالية عن نسخة نتيجة البحث، يعيد حساب النطاق من Markdown الحالي بدلاً من استخدام offsets قديمة.
- يمرر Flutter النطاق ونسخة المحتوى إلى `NoteMarkdownEditorScreen`. وعند جاهزية المحرر، يتحقق مسار Host من النطاق على المرآة الحالية قبل `goToSourceRange`. لا يُطبق Source Range قديم على Revision أحدث.
- البحث داخل المستند المفتوح يبقى وظيفة CodeMirror منفصلة؛ لا يغيّر هذا الفهرس ولا يستبدل البحث العام.

## اختبارات القبول

أضيفت حالتان تكامليتان إلى `test/features/notes/note_search_fallback_test.dart`:

1. **FTS + Source Ranges:** بحث AND يطابق مصطلحاً في العنوان وآخر في الجسم، ويتحقق من UTF-16 offset الصحيح بعد Emoji، ومن أن نتيجة العنوان فقط لا تدعي Source Range، ومن استبعاد الصفحات المؤرشفة والمحذوفة.
2. **Freshness بعد Commit:** يبني نتيجة على نسخة أولى، ثم يحفظ Markdown بنسخة أحدث، ويتحقق من اختفاء المصطلح القديم وظهور الجديد مع Source Range و`sourceContentVersion` مطابقين للمصدر الدائم.

وتبقى اختبارات التغطية السابقة ذات الصلة فعالة:
- `notes_search_index_batch_test.dart`: batching، إعادة بناء الإسقاط النهائي، وإبطال الإسقاط عند تغيّر المرفقات.
- `notes_search_index_retry_test.dart`: غياب FTS5، circuit/backoff، إصلاح Schema، واستئناف إعادة البناء.
- `notes_search_index_v12_migration_test.dart` و`notes_search_index_v13_migration_test.dart`: فهرسة Markdown والبيانات الوصفية والـaliases والمرفقات وإعادة البناء.
- `note_search_fallback_test.dart`: FTS5 disabled، تعذر MATCH، وبقاء الإسقاط pending.

## نتائج CI على كود التنفيذ

- Notes consolidated validation — run [51920536959](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51920536959): **778 اختبار Flutter ناجحاً**، وFlutter static analysis دون ملاحظات، وP02.3 fixture gate ناجح.
- CodeMirror validation — run [51920536978](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51920536978): **244 اختباراً ناجحاً**، بما في ذلك RTL/LTR والبروتوكول والجسر وRevision وLifecycle وHost.
- Android APK — run [51921055502](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51921055502) على HEAD الوثائقي النهائي: **Success**. نجح Flutter analysis و778 اختباراً، وبُني ARM32 Release وP02.3 Baseline وP03.3 Renderer QA وP05.4 Feature-Flag QA وP07 QA، واكتمل رفع جميع الـArtifacts. Artifacts: Release `17901643183`، TextField Baseline `17902226218`، Renderer QA `17901419474`، Feature-Flag QA `17902326371`، P07 QA `17901504900`.

## التغييرات وحدودها

- كود الإنتاج: لا تغيير. التنفيذ الحالي يحقق ملكية البحث والفهرسة والتنقل المحددة في P09.3؛ لم تظهر فجوة تستدعي تعديل NotesSearchIndex أو Repository أو SQLite schema.
- التغيير البرمجي: اختباران تكامليان إضافيان في `note_search_fallback_test.dart`.
- لا تعديل على Schema أو FTS tokenizer أو ترتيب الصلة أو صيغة Markdown أو `content_md`.
- لا فهرس موازٍ في JavaScript/Lezer/Widgets، ولا نقل لمسؤولية البحث العام إلى CodeMirror.
- لا تغيير في ملكية النص الحي أو مسار الحفظ أو TextField fallback.

**قرار الإغلاق:** P09.3 مكتملة من ناحية Search/FTS ونتائج Source Range والاتساق مع Revision وفق التغطية الآلية على SHA المذكور. هذا الإغلاق لا يدّعي أن literal fallback يطابق كل تفاصيل FTS5 tokenizer، ولا يحل محل اختبار تجربة المستخدم الميداني على جهاز فعلي.
