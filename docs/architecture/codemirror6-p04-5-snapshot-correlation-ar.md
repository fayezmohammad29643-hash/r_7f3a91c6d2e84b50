# P04.5 — Snapshot Correlation

**الحالة:** اكتمل عقد طلب/استجابة Snapshot في جسر WebView الحالي؛ لا يثبت Dart أي لقطة قبل مطابقة الطلب وهوية المستند والجلسة والتحقق من Revision وSHA-256.

## هوية الطلب والرد

ينشئ Host معرف `requestId` متزايداً وفريداً لكل طلب Snapshot، ويحتفظ بسياقه في Pending map محدود العدد. يتضمن السياق:

- `documentId` و`sessionId` و`editorId`.
- أجيال Host وPage وDocument التي أنشأت الطلب.
- ما إذا كان الطلب قراءة عادية أم جزءاً من Resync.

يرسل Host `requestId` مع هويتي المستند والجلسة إلى JavaScript. وتعيد JavaScript الهويات نفسها مع `requestId` وRevision والنص وSelection وChecksum. لا يكفي تطابق `requestId` وحده؛ يجب أن يطابق الرد أيضاً الصفحة والمحرر والمستند والجلسة النشطة.

كل طلب أحادي الاستخدام. بعد استهلاك Pending entry، تُهمل الردود المكررة أو المتأخرة أو المجهولة أو التي انتهت مهلتها. وأخطاء Snapshot تحمل `requestId` وهوية المستند والجلسة نفسها؛ فلا تظل العملية معلقة حتى timeout ولا يمكن لخطأ قديم أن ينهي طلباً أحدث. كما تُهمَل طلبات أُنشئت في Document/Page generation سابقة، ولا يمكنها تعديل مرآة الجلسة الحالية.

## Snapshot متماسكة

يلتقط JavaScript tuple غير قابل للتغيير قبل بدء حساب Checksum غير المتزامن:

`editorId, documentId, sessionId, revision, document, selection`.

قيمة Revision والنص وSelection في الرد تأتي كلها من حالة CodeMirror نفسها. بعد اكتمال التجزئة، يتحقق JavaScript من أن هوية المحرر والمستند والجلسة لم تتبدل؛ إذا تغيرت لا يرسل الرد القديم إلى Host.

## ترتيب ChangeBatch أثناء Snapshot

يعتمد العقد قاعدة High-water mark محددة بدلاً من الاعتماد على توقيت وصول الرسائل:

1. يحتفظ Dart بأعلى Revision لدفعة صالحة وصلت إليه أثناء Resync.
2. إذا كانت Revision في Snapshot أقل من `mirror.revision` أو أقل من أعلى Revision مرصودة، تُرفض باعتبارها `snapshot_superseded` ويعاد الطلب ضمن حد محاولات مضبوط.
3. إذا وصلت ChangeBatch قبل رد Snapshot، يسجل Dart Revision الأعلى؛ لن تستطيع اللقطة الأقدم استبدال النص المقبول، ويعاد طلب Snapshot.
4. إذا وصل رد Snapshot أولاً، تُقبل اللقطة المتماسكة عند Revision الملتقطة. أي دفعة تصل بعدها تُطبق فقط إذا كان `baseRevision` مطابقاً للمرآة الجديدة.
5. لا يطبق Host أي ChangeBatch أثناء Resync. لا يوجد دمج تلقائي بين Snapshot والدفعات المتراكمة؛ اللقطة المتماسكة هي نقطة إعادة المزامنة.

بهذا لا يمحو رد قديم تعديلاً سبق أن شاهده Dart، ولا يعتمد التعامل مع الدفعات على سباق زمني غير محدد.

## خوارزمية Checksum والترميز

الخوارزمية المعتمدة هي **SHA-256**. الإدخال هو بايتات **UTF-8 الصارمة** للنص الأصلي، دون أي Unicode normalization مثل NFC أو NFD. يكون الناتج lowercase hexadecimal بطول 64 حرفاً.

- تُرفض سلاسل UTF-16 ذات surrogate غير مزدوجة بدلاً من استبدالها بمحرف بديل أثناء UTF-8 encoding.
- يحسب Dart التجزئة عبر `NoteEditorChangeSet.inspectDocument`، وهي نفس نقطة قياس UTF-8 المستخدمة في المرآة.
- يستخدم JavaScript Web Crypto عند توافره، مع SHA-256 احتياطي محلي مطابق للمتصفحات/WebViews التي لا تتيح `SubtleCrypto`.
- لا تُستبدل المرآة قبل التحقق من شكل Checksum ومطابقته للنص حرفياً.

يتضمن بروتوكول v2 في JSON Schema شرط Checksum وتطابق الهويات ومعرف الطلب. وتمت إضافة Fixtures مشتركة للعربية والـEmoji، وغياب requestId، وUTF-16 غير السليم. كما رُفضت UTF-16 غير السليمة في Validators Dart وJavaScript.

## حالات الفشل

- هوية مستند أو جلسة غير مطابقة: رفض الرد، مع بقاء محتوى المرآة كما هو.
- Checksum غير صالح أو مختلف: رفض كامل للـSnapshot، دون رفع Revision أو استبدال النص.
- Revision قديم أو superseded: لا overwrite؛ إعادة طلب Snapshot ضمن سقف المحاولات.
- رد duplicate/late/unknown أو بلا Pending entry: تجاهل بلا أثر.
- خطأ تجزئة مرتبط بطلب: يُنهى الطلب المطابق فقط، وتتم إعادة المحاولة بعدّاد محدود ومعرّف جديد. timeout أو فشل Resync: تزال Pending entry؛ يعيد Host إنشاء الصفحة ويهيئها من آخر Mirror مقبول. أي رد يصل بعد timeout لا يعاد ربطه بطلب جديد.

لا يُسجل النص أو محتوى المستند ضمن Diagnostics عند الرفض.

## الاختبارات

تغطي الاختبارات SHA-256 القياسية، وتمثيل UTF-8 الدقيق للعربية والـCombining Marks والـEmoji، وعدم تطبيع Unicode، ورفض UTF-16 غير السليم. كما تغطي المرآة Checksum صحيحاً وغير صحيح، وHost رد جلسة أخرى، ورداً مكرراً، ورداً بعد timeout، وفجوة Revision والسباق بين ChangeBatch وSnapshot.

## الحدود المقصودة

- ما زال WebView الإنتاجي يستخدم رسالة v1 الحالية؛ تم تقوية هذا المسار مباشرة بهويات الطلب والرد وChecksum. عقد v2 مستقل ومحدد في Validators وSchema وFixtures، ولم يُفعّل على `main.js` بعد.
- لا تتغير SQLite أو `NotesRepository` أو `content_version` أو سجل `note_revisions`.
- TextField ما زال سطح الكتابة الافتراضي ومسار fallback.
- اختبارات CI لا تغني عن QA فعلي لرسائل WebView وIME على جهاز Android.
