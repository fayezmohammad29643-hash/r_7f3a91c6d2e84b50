# P01.5 — مراجعة Go / No-Go لجدوى CodeMirror وWebView

**تاريخ المراجعة:** 20 ديسمبر 2026  
**الحالة:** FINAL — GO WITH RESTRICTIONS (P01.4 PROVISIONAL PASS)  
**القرار التنفيذي:** السماح بالانتقال إلى P02 فقط؛ لا يوجد اعتماد لاستبدال محرر الإنتاج.  
**الفرع:** research/codemirror6-integration-architecture-20261219  
**PR:** #13 (يبقى Draft ومفتوحاً).  
**الجهاز الميداني:** realme C11 2021 / RMX3231 / Android 11 / RAM 4 GB.  
**البيئة المبلغ عنها:** WebView 159.0.8154.107 وMicrosoft Keyboard 9.12.19.14.

---

## 1. ملخص القرار

تُظهر الأدلة المتاحة أن مسار CodeMirror 6 داخل WebView قابل للاستمرار في نطاق التجربة على الجهاز المسجل: اختبارات العربية وIME والتفاعل اجتازت وفق إفادات المالك، بينما P01.4 اجتياز مبدئي لأن المالك يعتقد أن سيناريوهاتها نجحت لكن لم يؤكد عداداتها أو يرفق Telemetry. كما اجتازت اختبارات CI والتحليل وبناء APK على الشفرة التجريبية.

لكن الأدلة لا تبرر GO غير مشروطاً؛ إذ لم تُختبر أكثر من شركة مصنّعة أو لوحة مفاتيح واحدة، ولم تُرفق مقارنة نص خام أو تسجيلات للجلسة أو قيم Telemetry الخاصة بـP01.4. لذلك القرار هو:

> **GO WITH RESTRICTIONS — ابدأ P02، وأبقِ CodeMirror معزولاً عن محرر الإنتاج حتى اجتياز بوابات الحزم التالية.**

هذا القرار لا يغير بنية الإنتاج، ولا يربط Spike بـNotesRepository أو SQLite، ولا يسمح بإزالة TextField أو أي محرر قائم.

## 2. نطاق الجهاز والمنصة

| البند | ما تم إثباته/تسجيله | الحد |
|---|---|---|
| الجهاز | realme C11 2021 / RMX3231 | جهاز OEM واحد |
| نظام التشغيل | Android 11 | لا تعميم على إصدارات Android أخرى |
| RAM | 4 GB | القيمة مقدمة من المالك |
| WebView | 159.0.8154.107 | قيمة مبلغ عنها؛ لم تُقرأ مباشرة من الجهاز خلال المراجعة |
| لوحة المفاتيح | Microsoft Keyboard 9.12.19.14 | IME واحدة فقط |
| iOS | خارج نطاق الإصدار وفق قرار المالك | لا استنتاج بشأن WKWebView أو iOS |
| لوحة مفاتيح فعلية | N/A — غير متوفرة | ليست نتيجة PASS |

مصفوفة الجهاز والاستثناء وحدود التغطية محفوظة في codemirror6-p01-device-matrix-ar.md.

## 3. سجل نتائج P01.1–P01.4

| الوحدة | النتيجة | مصدر الإثبات | القيد الرئيسي |
|---|---|---|---|
| P01.1 — Device Matrix | COMPLETE WITH OWNER-APPROVED SCOPE EXCEPTION | بيانات الجهاز واعتماد المالك | لا يوجد جهاز OEM ثانٍ |
| P01.2 — Arabic / RTL / IME | PASS | إفادة المالك | جهاز واحد وIME واحدة؛ لا raw text diff مرفق |
| P01.3 — Mobile Interaction | PASS | إفادة المالك | الاختبارات على الجهاز المسجل؛ لوحة المفاتيح الفعلية N/A |
| P01.4 — WebView Lifecycle | PROVISIONAL PASS | تقدير المالك | المالك يعتقد نجاح السيناريوهات؛ أعداد الدورات وقيم Telemetry غير مؤكدة |

### تفاصيل P01.2

أفاد المالك بنجاح إدخال النص العربي الطويل والتشكيل، والمحتوى العربي/الإنجليزي المختلط، والأرقام والروابط وEmoji والمحارف المركبة، واختبارات IME والاقتراحات والتصحيح والحذف والتنقل بالمؤشر. كما أكد نجاح اتجاه RTL/LTR التلقائي على APK المحدّث. لا توجد مقارنة نص خام قبل/بعد محفوظة؛ لذلك يظل هذا اجتيازاً ميدانياً وفق الإفادة ومقيداً بالبيئة المسجلة.

### تفاصيل P01.3

أفاد المالك بنجاح تحديد الكلمات والفقرات والمستند، ومقابض التحديد، وCopy/Cut/Paste متعدد الأسطر، وإظهار/إخفاء لوحة المفاتيح والعودة للتركيز، وتغيير حجم الخط، وTalkBack. لا توجد لوحة مفاتيح فعلية متاحة، لذلك يسجل ذلك N/A لا PASS.

### تفاصيل P01.4

قال المالك إنه يعتقد أن سيناريوهات Lifecycle Smoke التي شرحناها نجحت ولم يذكر فقداً للنص أو فشلاً واضحاً. يحدد البروتوكول المستهدف خمس دورات فتح/إغلاق، وثلاث دورات إرسال التطبيق إلى الخلفية ثم العودة، وخمس عمليات إعادة إنشاء WebView؛ لكن لا توجد لقطة للعدادات أو تأكيد رقمي يثبت بلوغ كل عدد. كما لا توجد قيم Page ready / Editor ready / Host RSS / JS heap / maximum heartbeat gap / suspected stalls / stale messages dropped، ولم يُحدد هل كانت نتيجة Snapshot التفصيلية PASS أم RECOVERED. لذلك تسجل P01.4 كاجتياز مبدئي وفق تقدير المالك، لا كإثبات رقمي مكتمل، ولا نستنتج أن العدادات تساوي صفراً.

## 4. تحقق CI والبناء

تم تشغيل وفحص CI على الشفرة البرمجية في commit 28356392027ebc22f2a7f4c58f0b1e0df11cf02d. أحدث commit بعده قبل هذه المراجعة كان توثيقياً فقط، ولا يغير الشفرة التي اجتازت CI.

| التحقق | النتيجة المسجلة |
|---|---|
| CodeMirror JS bundle + اتجاه RTL/LTR | 5/5 JavaScript tests passed |
| Dart Bridge + Lifecycle tests | 13/13 passed |
| Targeted Dart analysis | No issues found |
| Full Flutter analysis | No issues found |
| Full Flutter test suite | 514/514 passed |
| Android 32-bit Release APK | Build success; artifact uploaded |

GitHub Actions:
- CodeMirror validation: [run 50670286016](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/50670286016) — Success.
- Notes consolidated validation: [run 50670285974](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/50670285974) — Success.
- Android APK build: [run 50670286001](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/50670286001) — Success.

هذه نتائج آلية على الشفرة التجريبية؛ لا تستبدل التحقق الميداني، ولا تثبت التوافق مع أجهزة غير الجهاز المسجل. أحدث commit مصدر برمجي اجتاز هذه التحققات هو 2835639...؛ التغييرات اللاحقة المذكورة أعلاه توثيقية.

### إعادة تشغيل التحققات على PR #13

شغّلت GitHub Actions التحققات الثلاثة على PR head commit 590723de49bec5e5665173668046e99a10350cad، واكتملت جميعها بنجاح:

| Workflow | Run | النتيجة |
|---|---:|---|
| CodeMirror 6 spike validation | 50675474276 | Success — bundle وRTL/LTR وDart format/analyze وBridge/Lifecycle tests |
| Observant Notes consolidated validation | 50675474260 | Success — formatting وfull Flutter analysis وfull Flutter tests |
| Build Observant APK | 50675474290 | Success — Android 32-bit Release APK built and uploaded |

رابط بناء APK: [Build Observant APK — run 50675474290](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/50675474290).  
اسم Artifact: Observant-Release-32bit؛ الحجم المضغوط 24,795,094 bytes؛ تنتهي صلاحيته في 27 ديسمبر 2026 الساعة 20:28:05 UTC.  
هذه إعادة تحقق على commit توثيقي؛ لم يتغير مصدر التطبيق عن commit الشفرة 28356392027ebc22f2a7f4c58f0b1e0df11cf02d.

تم بعد ذلك إنشاء commit توثيقي إضافي 13a138debd37ec1e202e54b553be6f902c113d29 لتسوية وصف P01.4 في مصفوفة الجهاز. لم يُشغّل Actions على هذا commit؛ لم تتغير فيه ملفات مصدر أو workflow، ولم يظهر له أي run في GitHub Actions.


## 5. العيوب والمخاطر وتصنيف الشدة

لا يوجد عيب P01 قابل لإعادة الإنتاج أبلغ عنه المالك على الجهاز المسجل. هذا يعني No known reproducible blocker ضمن النطاق المختبر، ولا يعني خلو المنتج من العيوب خارج هذا النطاق.

| المعرف | الخطر/الملاحظة | التصنيف | الشدة | المعالجة/الشرط |
|---|---|---|---|---|
| R-01 | تغطية OEM واحدة فقط | Coverage limitation | متوسطة | الإبقاء على استثناء P01.1؛ إضافة جهاز ثانٍ قبل توسيع الإطلاق إن توفر |
| R-02 | لوحة مفاتيح واحدة فقط | Coverage limitation | متوسطة | إعادة IME smoke على Gboard أو لوحة أخرى عند توفرها |
| R-03 | لا توجد مقارنة نص خام أو تسجيلات للاختبارات اليدوية | Evidence limitation | متوسطة | حفظ Fixtures ونتائج نصية/لقطات في P02 وما بعده |
| R-04 | قيم P01.4 الرقمية غير مرفقة | Evidence limitation | منخفضة إلى متوسطة | جمع startup/memory/heartbeat/session counters في اختبارات Host اللاحقة |
| R-05 | لا توجد تغطية iOS لهذا الإصدار | Explicit scope exclusion | خارج تقييم Android الحالي | إبقاء iOS خارج قرار الإصدار الحالي؛ فتح تقييم منفصل عند تغيير النطاق |
| R-06 | لوحة مفاتيح فعلية غير متاحة | N/A | غير منطبق | لا تعامل كنجاح أو فشل؛ يختبر لاحقاً إذا أصبحت ميزة مدعومة ومتاحة |

لا توجد شدة Blocker/Critical مثبتة من النتائج الحالية. قيود التغطية والأدلة ليست أخطاء برمجية مثبتة، لكنها تمنع قرار Go غير المشروط.

## 6. القرار وبوابات الانتقال

### القرار

GO WITH RESTRICTIONS

### المسموح الآن

1. بدء P02 — أساس المستودع والقرارات والقياس.
2. تثبيت إصدارات Flutter/Dart/WebView/npm ومتطلبات minSdk وفحص lockfiles.
3. بناء Fixtures قياس على الجهاز نفسه ومقارنة زمن فتح/كتابة محرر TextField الحالي.
4. حفظ ADRs وقياسات Baseline وفصل قياس UI عن Bridge وRepository.

### غير المسموح بهذا القرار

1. استبدال NoteMarkdownEditorScreen أو توجيه Notes route إلى CodeMirror.
2. تعديل NotesRepository أو SQLite schema أو عقد الحفظ اعتماداً على نتائج P01 وحدها.
3. حذف TextField أو محرر قديم أو إزالة اعتمادية قائمة.
4. إعلان توافق عام مع Android أو Gboard أو OEMs أخرى أو iOS.
5. إطلاق CodeMirror للمستخدمين أو إغلاق PR #13/دمجه تلقائياً.

### شروط استمرار P02 إلى P03 وما بعدها

- اعتماد خط أساس أداء قابل للتكرار على الجهاز المسجل قبل تغيير سطح التحرير.
- عدم تخفيف حدود Android/minSdk أو ترقية WebView إلا بقرار موثق وبناء متحقق.
- قبل بدء P03، يلزم تأكيد مالك المشروع أن عدادات P01.4 حققت الأعداد المستهدفة (5/3/5) وتحديد نتيجة Snapshot النهائية PASS أو RECOVERED؛ عند عدم القدرة على التأكيد، يعاد تشغيل P01.4 على الجهاز نفسه. وبعد إنشاء Host الإنتاجي، تعاد اختبارات lifecycle وIME وتجمع Telemetry الفعلية؛ لا يكفي Spike القديم لإثبات Lifecycle الخاص بـHost الجديد.
- إضافة جهاز OEM/IME آخر قبل توسيع نطاق الإطلاق متى أصبح متاحاً، مع إبقاء نتائج كل جهاز مستقلة.
- إعادة فتح P01 فور ظهور فقد نص أو خلل IME/Selection/Lifecycle جوهري قابل لإعادة الإنتاج.

## 7. الخلاصة

اجتاز المسار التجريبي P01 على الجهاز المتاح وفق إفادات المالك ونتائج CI الموثقة. الأدلة الحالية كافية للاستثمار المنضبط في P02، لكنها ليست كافية لاعتماد محرر الإنتاج أو تعميم التوافق.

**قرار P01.5 النهائي:** GO WITH RESTRICTIONS — PROCEED TO P02 ONLY؛ وتظل P01.4 PROVISIONAL إلى حين تأكيد الأعداد ونتيجة Snapshot قبل P03.
