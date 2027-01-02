# P04.7 — عقد الأخطاء والمصالحة (Error and Resync Contract)

**الحالة البرمجية:** IMPLEMENTED — نتيجة CI النهائية تسجل بعد اختبار HEAD المحتوي على هذا التغيير.

## النطاق والملكية

توحّد هذه المرحلة تصنيف أخطاء جسر المحرر وسياسة التعامل معها بين Flutter/Dart وعقد JavaScript. دُمجت السياسة في مسار WebViewNoteEditorHost الفعلي الذي يستخدم حالياً Envelope v1؛ لم يتم تبديل إصدار البروتوكول على السلك إلى v2 ضمن P04.7. يظل CodeMirror مالك النص الحي، ويظل NoteEditorDocumentMirror مرآة Dart للحالة المقبولة فقط. لا تنشئ هذه المرحلة مخزناً أو شجرة نحو موازية، ولا تغيّر SQLite أو note_pages.content_md أو Repository أو content_version أو سجل المراجعات.

المصدر المشترك للتصنيف هو tool/codemirror6_spike/protocol/v2/errors.json، وتُطابقه خريطة Dart في note_editor_bridge_error_contract.dart وخريطة JavaScript في error_contract.js. تقارن اختبارات الطرفين كل مدخل بالملف المشترك حتى لا تختلف أسماء الفئات أو الأفعال بين اللغتين.

## جدول السياسة

| الفئة | أمثلة آمنة على الرموز | الإجراء الحتمي |
|---|---|---|
| protocolMismatch | نسخة أو Envelope غير متوافقة، رسالة أو payload غير معروف | رفض الرسالة وعدم تطبيقها، ثم إعادة إنشاء صفحة WebView من آخر مرآة Dart مقبولة؛ حد التعافي الآلي واحد، وبعده Retry صريح أو fallback. |
| staleSession | رسالة من Editor/Session متقاعدة أو Snapshot بهوية correlation قديمة | تجاهلها؛ لا تعديل للمرآة، ولا ACK، ولا Resync يؤثر في الجلسة الحالية. |
| revisionGap | قاعدة revision لا تساوي revision المرآة أو دفعة متقادمة/مفقودة | إيقاف قبول الدفعات وطلب Snapshot correlated جديد؛ لا تُطبّق الدفعة ذات الفجوة. |
| invalidRange | مدى خارج المستند، متداخل، غير مرتب، أو يقسم surrogate pair | رفض ChangeSet كاملة بشكل ذري وطلب Snapshot؛ لا يتغير النص أو Revision جزئياً. |
| snapshotMismatch | checksum غير مطابق أو Snapshot أقدم من high-water mark | رفض Snapshot بلا تغيير المرآة وإعادة الطلب بـrequestId جديد؛ الحد الحالي ثلاث محاولات، ثم إعادة إنشاء الصفحة من المرآة المقبولة. |
| messageTooLarge | تجاوز حد الجسر أو حد الحدث/المستند | رفض الرسالة قبل تفسيرها أو تمرير محتواها إلى Diagnostics، ثم إعادة إنشاء الصفحة مع الاحتفاظ بالمرآة المقبولة. |

الرموز غير المعروفة أو غير الموثوقة لا تُعاد كما وردت: تُحوّل إلى protocol_mismatch (fail closed). لا تُسجل الرسالة الخام أو نص Markdown أو محتوى Snapshot في Diagnostics. بيانات التشخيص المسموح بها هي الفئة والفعل والقياسات الرقمية المحدودة فقط.

رسالة `outboxOverflow` لا تبدأ Snapshot Resync إلا بعد اجتياز التحقق البنيوي والتحقق من هوية المستند/الجلسة واتساق القياسات مع حدود Outbox وRevision المرآة. أما القياسات المزورة أو الحقول غير الصحيحة فهي خرق لعقد الجسر: تُرفض الرسالة ولا تُستخدم أرقامها، وتُعاد صفحة WebView من آخر مرآة مقبولة عبر `protocolMismatch` بدلاً من تنفيذ Resync اعتماداً على بيانات غير موثوقة.

## الدمج في المسارات الإنتاجية والتجريبية

- WebViewNoteEditorHost._onMessage يطبّق حدود حجم UTF-8 قبل المعالجة. مخالفة الحجم تُصنّف messageTooLarge، وأخطاء Envelope/النسخة تتحول إلى protocolMismatch.
- اختلاف editorId أو هوية Snapshot المتقاعدة يُعامل كـstaleSession ويُهمل دون تحرير الطابور أو تغيير المرآة.
- _handleChangeBatch يمرر أسباب Mirror المحددة إلى العقد؛ فجوة revision تُطلب لها Snapshot، وأخطاء المدى تُرفض ذرياً ثم تصالح Snapshot.
- _handleEditorError لا يقبل إلا رموزاً معروفة في catalog. أخطاء checksum المرتبطة بطلب Snapshot تُرجع snapshot_mismatch إلى حلقة إعادة المحاولة، مع إبقاء requestId أحادي الاستخدام.
- _handleSnapshotMessage لا يثبت Snapshot إلا بعد مطابقة correlation والهوية والـrevision والـchecksum. الاستجابة المتقادمة أو المخالفة لا تستبدل آخر حالة مقبولة.
- NoteEditorProtocol في Dart وprotocol_v2.js في JavaScript يرفقان قرار التعافي باستثناء التحقق، دون تفعيل v2 في WebView الإنتاجي.

## الاختبارات

- note_editor_bridge_error_contract_test.dart وerror_contract.test.js يتحققان من تطابق كل الرموز والفئات والأفعال مع catalog المشترك ومن fail-closed للرموز المجهولة.
- webview_note_editor_host_test.dart يغطي استعادة الصفحة عند protocol mismatch ورسائل الأحداث كبيرة الحجم، رفض المدى غير الصحيح مع Snapshot reconciliation، وإعادة Snapshot checksum mismatch بمعرف طلب جديد دون تعديل المرآة قبل قبول الرد.
- اختبارات Protocol v2 تتأكد من حمل قرار التعافي مع أخطاء Dart/JavaScript.

## الحدود غير الداخلة في P04.7

هذه المرحلة لا تفعل Protocol v2 ولا تغيّر عقد الرسائل v1 المستخدم فعلياً؛ لا تنقل المحرر إلى وضع الإنتاج الافتراضي ولا تستبدل TextField fallback؛ لا تغيّر Quill أو NoteMarkdownEngine أو AST أو NoteMarkdownView؛ ولا تغيّر التخزين الدائم. يظل اختبار IME/Gboard/الكتابة الفعلية على جهاز Android وQA الميداني شرطاً منفصلاً قبل تعميم المحرر.

## نتيجة التحقق النهائي — 22 ديسمبر 2026

**الحالة: IMPLEMENTED / TARGETED CI PASS / FULL FLUTTER PASS / ANDROID BUILD PASS.**

- SHA الكود المتحقق: `358c1dd832fb239e8487efb78c8bca7631ab3446`.
- CodeMirror validation Run `51047202171`: نجاح بناء الأصول والتحقق من سلامتها وRTL/LTR، و**126/126 Node tests**، و**182/182 Dart bridge/host tests**، وDart format/analyze.
- Notes consolidated Run `51047202309`: نجاح التحليل الكامل وP02.3 fixture/percentile checks و**677/677 Flutter tests**.
- Android APK Run `51047202207`: نجاح Flutter quality gate وبناء Release ARM32 وP02.3 Profile وP03.3 Renderer QA APKs ورفع Artifacts.

أُصلحت في Host/Tests أربع نقاط ظهرت في CI: عدم رفع resync high-water mark لدفعة مرفوضة، عدم إعادة محاولة Snapshot بسبب stale-session كأنه snapshot-mismatch، التمييز بين diagnostics الآمنة ومحتوى الرسالة الكبيرة، والتعامل مع قياسات Outbox المزورة كخرق بروتوكول يؤدي إلى إعادة إنشاء الصفحة من المرآة المقبولة. لم تتغير ملكية النص الحي أو SQLite/Repository أو مسار TextField الاحتياطي.
