# P04.6 — Backpressure and Queue

**الحالة:** أُضيفت Outbox محدودة ومرتبة لتغييرات CodeMirror، مع إقرار صريح من Dart، وقياس ضغط الطابور، ومصالحة Snapshot عند تجاوز الحدود أو توقف الإقرارات.

## العقد التشغيلي

لا ينتظر CodeMirror رد Flutter أثناء تحديث المستند أو المؤشر أو DOM. يضيف Update Listener دفعة التغيير إلى Outbox محلياً ثم يعود فوراً. لا ينفذ الطابور أي انتظار غير متزامن داخل معاملة CodeMirror.

ترسل Outbox دفعة واحدة فقط في كل مرة. تبقى بقية الدفعات بترتيب FIFO، ولا تُرسل الدفعة التالية حتى يؤكد Host أن Dart Mirror اعتمدت السابقة بالكامل. يمر الإقرار عبر `acknowledgeChangeBatch(revision)`، ولا يصدر إلا بعد نجاح `NoteEditorDocumentMirror.applyChangeBatch` وتثبيت Revision في Dart.

يرفض الإقرار غير المطابق للدفعة الموجودة في مقدمة الطابور. التكرار أو القفز أو الإقرار خارج الترتيب لا يحرر الطابور. إذا رفض JavaScript الإقرار أو تعذر تنفيذه، يبدأ Host المصالحة بدلاً من السماح بتراكم غير متزامن.

## حدود الضغط

تُقاس بايتات الرسالة بعد UTF-8 encoding للـJSON الكامل الذي سيعبر الجسر، بما في ذلك Envelope وهوية المحرر:

| الحد | القيمة |
|---|---:|
| الدفعات المعلقة، بما فيها الدفعة قيد الإرسال | 32 |
| مجموع بايتات الطابور | 256 KiB |
| حجم ChangeBatch الواحدة | 128 KiB |
| مهلة إقرار الدفعة قيد الإرسال | 3,000 ms |

يُرفض إدراج دفعة إذا تجاوزت حدها الفردي، أو تجاوز العدد/الحجم الإجمالي، أو انقطع تسلسل `baseRevision → revision`. ويبدأ Resync كذلك عند فشل الإرسال أو انقضاء مهلة الإقرار، حتى لو لم تصل دفعة أخرى بعد. لا تبقى ذاكرة الطابور في نمو غير محدود.

## القياس والتشخيص

تحتفظ Outbox بآخر Revision أُرسل، وآخر Revision أقرّه Dart، وRevision الأعلى المرصودة، وعدد الدفعات والبايتات المعلقة، وعمر أقدم دفعة، وعمر الدفعة قيد الإرسال، وزمن آخر إقرار.

عند تجاوز حد الضغط، ترسل رسالة صغيرة بلا نص المستند تتضمن هوية Document/Session، وسبب الضغط، وRevision، وقياسات الطابور. يتحقق Host من الهوية، والعلاقات بين آخر Revision أُرسل وأُقرّ، ومن حدود القياسات قبل بدء Resync. لا يدخل نص Markdown في Diagnostics.

## Snapshot fence والاستمرار بعد المصالحة

عند بدء Resync:

1. تتوقف Outbox عن إرسال ChangeBatch جديدة، مع استمرار CodeMirror في قبول الكتابة محلياً.
2. عند استدعاء Snapshot، ينشئ JavaScript Fence على Revision الملتقطة، ويمسح الدفعات الأقدم لأن محتواها داخل Snapshot.
3. كل تغيير يحصل بعد Fence يُحتفظ به في Recovery Queue جديدة، بنفس حدود العدد والبايتات، ولا يُرسل قبل قبول Snapshot.
4. لا يقبل Dart Snapshot إلا إذا طابق requestId وهوية المستند والجلسة والصفحة، وكان Revision غير قديم، وChecksum SHA-256 مطابقاً.
5. بعد قبول Snapshot، يستأنف Host الطابور باستخدام requestId وRevision وهوية المستند والجلسة نفسها. تُرسل تغييرات ما بعد Fence بترتيبها وتستأنف الإقرارات المتسلسلة.
6. إذا امتلأ Recovery Queue أثناء انتظار Snapshot، يُرفع High-water mark وتُرفض اللقطة الأقدم أو يُرفض استئناف الطابور، ثم تؤخذ Snapshot أحدث. لا تُدمج الدفعات اعتباطياً ولا تُسقط تعديلات ما بعد Fence بصمت.

يمنع هذا التصميم حالتين خطرتين: استمرار إرسال Delta مبنية على Revision لم يعد معتمداً، وفقد التغييرات التي تحدث أثناء حساب Checksum أو انتظار Dart لقبول Snapshot.

## حدود الرسائل والبيانات

- لا يُرسل النص الكامل مع كل ضغطة مفتاح؛ الرسائل اليومية ChangeBatch فقط. النص الكامل يُرسل عند Initialize أو Snapshot أو مصالحة مطلوبة.
- رسائل Selection تبقى صغيرة ومستقلة عن إقرار المستند، ولا تعطل Outbox.
- إنشاء Session جديدة يعيد تهيئة Revision والطابور. إغلاق المستند أو إعادة تهيئة JavaScript يبدأ من حالة المرآة المقبولة فقط.
- ما زال WebView الإنتاجي يستخدم Envelope v1؛ تم تنفيذ الإقرار وأحداث الضغط عبر API محلية في الصفحة. لم يتم تفعيل عقد Protocol v2.
- لم تتغير SQLite أو NotesRepository أو `content_version` أو سجل `note_revisions`.
- TextField يبقى سطح الكتابة الافتراضي والـfallback.

## الاختبارات

تغطي اختبارات JavaScript FIFO ووجود دفعة واحدة قيد الإرسال، وترتيب الإقرارات، ورفض ACK المكرر/الخارج عن الترتيب، وحدود العدد والبايتات وحجم الدفعة، وانقطاع تسلسل Revision، وSnapshot fence، وإعادة تشغيل Recovery Queue، وإعادة Snapshot عند تجاوزها، وفشل الإرسال، وانقضاء مهلة ACK، وقياسات عمر الطابور وزمن الإقرار.

وتغطي اختبارات Host قبول الدفعة ثم إرسال ACK، ورفض ACK ثم Resync، والتحقق من ضغط Outbox وقياساته، وتجميد الدفعات، وSnapshot correlation، والسباق بين Overflow وSnapshot، وإعادة فتح الطابور من Fence مقبول.

## معيار الإغلاق

نجاح اختبارات `npm test`، وDart format/analyze، واختبارات WebView Host وDocument Mirror، ومجموعة Flutter الكاملة، وبناء Android APK على SHA النهائي. ويظل اختبار IME/Gboard الفعلي على جهاز Android خطوة QA منفصلة.


## نتيجة التحقق الآلي لـP04.6 — 22 ديسمبر 2026

تم فحص HEAD السابق لإغلاق P04.7، SHA e2b5aec7d9322c300bab9f01a068757d5a2b815f، وكانت نتائج GitHub Actions المرتبطة به:

- CodeMirror bundle وnpm test وRTL/LTR وDart bridge tests: Success؛ عدد اختبارات Node في الحزمة 123.
- اختبارات Dart المستهدفة للـHost/Bridge/Lifecycle: 180 passed.
- تحليل Flutter الكامل: Success، ومجموعة Flutter الكاملة: 672 passed.
- بناء Android 32-bit Release APK ورفع Artifact: Success.
- Runs: CodeMirror 51028485428، Notes 51028485374، Android APK 51028485441. جرى فحص Jobs وSteps وLogs لكل تشغيل.

**النتيجة:** P04.6 IMPLEMENTED / CI PASS على SHA المذكور. هذا الدليل يخص تنفيذ P04.6 قبل تغييرات P04.7؛ ستضاف نتيجة HEAD النهائي بعد تحقق CI من إغلاق الحزمة كاملة. يظل اختبار IME/Gboard الفعلي على جهاز Android خطوة QA ميدانية مستقلة، كما أن المضيف الإنتاجي ما زال يستخدم Envelope v1 ولا يعني إغلاق P04.6 تفعيل Protocol v2.

## نتيجة التحقق التكاملي عند إغلاق P04 — 22 ديسمبر 2026

تمت إعادة تشغيل اختبارات P04.6 على HEAD الذي يجمع P04.6 وP04.7:

- Code commit: `358c1dd832fb239e8487efb78c8bca7631ab3446`.
- JavaScript: **126/126** اختباراً ناجحاً، بما يشمل FIFO وACK المتسلسل وحدود الطابور وSnapshot Fence وRecovery Queue.
- Dart المستهدف: **182/182** اختباراً ناجحاً، بما يشمل WebView Host وDocument Mirror وBridge وLifecycle.
- مجموعة Flutter الكاملة: **677/677** اختباراً ناجحاً، مع نجاح `flutter analyze` وعدم وجود Issues.
- بناء Android 32-bit Release وP02.3 TextField baseline profile وP03.3 Renderer QA APK: Success.

Runs النهائية على SHA نفسه: CodeMirror `51047202171`، Notes `51047202309`، APK `51047202207`. نجحت Jobs وSteps في التشغيلات الثلاثة. هذه النتيجة تثبت استمرار P04.6 بعد دمج تغييرات P04.7، ولا تستبدل اختبارات IME/Gboard الميدانية المقررة ضمن قبول الجوال لاحقاً.
