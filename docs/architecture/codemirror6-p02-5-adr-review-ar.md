# P02.5 — مراجعة سجل القرارات المعمارية وبوابات الانتقال

**تاريخ المراجعة:** 21 ديسمبر 2026  
**الحالة:** `ADR REVIEW COMPLETE — P02 CLOSED WITH EXPLICIT P03 ENTRY BLOCKER`  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13 — مفتوح وDraft وغير مدموج  
**HEAD عند المراجعة:** `b19168f731994e0f13bfcd2039c24a61b302feeb`

---

## 1. نطاق المراجعة

تمت مراجعة سجل القرار الأساسي `codemirror6-integration-architecture.md`، وقرار المنصة والتبعيات P02.2، وتقارير P01.4/P01.5، وخارطة التنفيذ v3.1، ونتائج قياس TextField P02.3 وقياس قاعدة البيانات P02.4.

هذه مراجعة اتساق واكتمال للقرارات؛ ليست اعتماداً لإطلاق CodeMirror، ولا إثباتاً لتوافق iOS، ولا بديلاً عن اختبارات الجهاز.

## 2. سجل القرارات المعمارية المعتمد

| القرار | المرجع والدليل | نتيجة المراجعة |
|---|---|---|
| استخدام CodeMirror 6 الرسمي داخل WebView محلية بدلاً من اعتباره محرر Dart أصلياً | ADR الأساسي، القسمان 1 و3 | CONFIRMED |
| إبقاء CodeMirror معزولاً وعدم توجيه Notes route إليه في P03 | ADR الأساسي، الأقسام 1 و8 و10؛ قرار P01.5 | CONFIRMED |
| بقاء Markdown المصدر هو المستند الدائم؛ SQLite/NotesRepository يظلان مصدر الحقيقة | ADR الأساسي، القسم 4؛ عقد الملاحظات الحالي | CONFIRMED |
| عدم تغيير Schema أو Repository أو Autosave ضمن P02/P03 Host bootstrap | ADR الأساسي، الأقسام 2 و4 و8 | CONFIRMED |
| الاحتفاظ بـNoteMarkdownEngine كمرجع دلالي لـObservant؛ CodeMirror Markdown language لخدمات التحرير فقط | ADR الأساسي، القسم 6 | CONFIRMED |
| إبقاء Math/Mermaid وعرض Observant في طبقة Flutter الحالية بدلاً من نسخها إلى WebView الآن | قرار الفصل بين المحرر والعارض في ADR وخارطة التنفيذ | CONFIRMED — يعاد النظر فقط بقرار منفصل |
| عدم بناء Flutter custom ST/viewport بالتوازي مع CodeMirror؛ الاستفادة من viewport الخاص بـCodeMirror أولاً | حدود Option A وقيود العرض في ADR | CONFIRMED — لا حاجة إلى سطح تمرير ثانٍ في P03 |
| إبقاء WebView عند `4.10.0` مع Android implementation `4.10.1` للحفاظ على Android API 21 | P02.2، الأقسام 3 و9 | CONFIRMED |
| عدم الادعاء بدعم iOS أو deployment target قبل إنشاء مشروع iOS وبناء Xcode فعلي | P02.2، القسم 4 | CONFIRMED — iOS غير مثبت وخارج النطاق الحالي |
| عدم تحميل CDN أو HTML غير موثوق، وعدم منح JavaScript Native bridge عاماً | ADR الأساسي، الأقسام 3 و5 و7 و9 | CONFIRMED كمتطلبات؛ التنفيذ الأمني ما زال ضمن P03 |

## 3. مراجعة بوابات P02

| البوابة | الحالة | ملاحظة |
|---|---|---|
| P02.1 — فرع وCI baseline | PASS | فُحصت أحدث ثلاثة workflows؛ Notes وCodeMirror وAndroid APK جميعها Success |
| P02.2 — Dependency/Platform ADR | PASS WITH IOS EXCLUSION | Android API 21 والـlockfiles والـpins موثقة؛ iOS غير قابل للبناء في المستودع الحالي |
| P02.3 — TextField field baseline | PASS — 3/3 RUNS ACCEPTED | ثلاث تشغيلات Profile على RMX3231؛ النتائج وحدود القياس موثقة في تقرير P02.3 |
| P02.4 — Database benchmark separation | PASS — CI DIAGNOSTIC ONLY | إعادة استخدام Benchmark SQLite الحالي؛ لا تغيير Schema/Repository؛ نتائج Linux runner ليست قياس هاتف |
| P02.5 — ADR review | PASS WITH OPEN GATES | هذا التقرير يثبت اتساق القرارات وحدودها، ولا يرفع بوابة P01.4 الميدانية |

## 4. بوابات لا يجوز اعتبارها مغلقة

### P01.4 — Lifecycle smoke field evidence

الحالة الحالية في تقرير P01.4 هي `PROVISIONAL PASS — OWNER ASSESSMENT`. لم تُرفق قراءة تؤكد:
- خمس دورات فتح/إغلاق للشاشة.
- ثلاث دورات Background/Resume.
- خمس عمليات WebView recreation.
- النتيجة التفصيلية للـfinal Snapshot: `PASS` أم `RECOVERED`.

كما أن أرقام Page ready/Editor ready/RSS/JS heap/heartbeat/stale-message counters غير موثقة. لا نفترض أنها صفر.

**هذه بوابة دخول صريحة قبل بدء P03 وفق قرار P01.5.** يلزم تأكيد المالك للأعداد ونتيجة Snapshot، أو إعادة تشغيل P01.4 على الجهاز نفسه. لا تُعد نتائج P02.3 بديلاً عنها؛ فهي تقيس TextField ولا تغلق Lifecycle الخاص بـWebView.

### حدود المنصة والتجربة

- iOS deployment target/build: NOT VERIFIED؛ لا Podfile ولا Xcode project/workspace ولا macOS workflow.
- الجهاز الميداني المثبت: realme C11 2021 / RMX3231 / Android 11 فقط.
- لوحة المفاتيح المثبتة: Microsoft Keyboard فقط؛ لا تعميم على Gboard أو OEM آخر.
- P02.3 يقيس Controller-to-frame proxy وليس زمن ضغطة IME end-to-end.
- P02.4 أرقام CI تشخيصية وليست مقارنة جهاز.
- لا توجد بعد مقارنة أداء ميدانية بين TextField وCodeMirror.

## 5. قرار P02.5

**P02.5 مكتملة من ناحية مراجعة ADR وتوثيق سجل القرارات.** قرارات الملكية والمحلل والتبعيات والمنصات وحدود WebView متسقة ولا تتطلب تغييراً في Schema أو مسار الحفظ.

**لكن لا يصدر هذا التقرير تصريحاً بتجاوز P01.4 أو تشغيل P03 قبل إغلاق شرطه.** لا يتم ربط WebView بـNoteMarkdownEditorScreen أو NotesRepository، ولا إنشاء production host على الفرع، قبل تأكيد 5/3/5 ونتيجة Snapshot النهائية أو إعادة smoke.

## 6. شروط بدء P03 بعد إغلاق البوابة

بعد توثيق تأكيد P01.4، ينفذ P03 على مراحل صغيرة:
1. NoteEditorHost contract وFake Host واختبارات أوامر/أحداث lifecycle دون Platform View.
2. WebView Host محلي محدود الصلاحيات مع allowlist للرسائل والتنقل وCSP وحدود حجم payload.
3. إدارة Session واحدة وEditorView واحدة، ومعالجة load failure وrenderer termination وdispose.
4. Bundle محلي reproducible وفحص assets وعدم وجود network dependency.
5. اختبارات widget مع Fake Host واختبارات أمنية/دورة حياة، ثم Android build.
6. لا توصيل إلى NotesRepository ولا تغيير محرر الإنتاج ضمن P03؛ يظل TextField المسار المرئي حتى بوابات P04/P05 والقرار المنفصل.

بعد P03، يأتي P04 لعقد Bridge/Revision/Mirror وSnapshot resync، ثم P05 لتشغيل CodeMirror. لا تُجرى مقارنة الأداء إلا بعد أن يستخدم مسار CodeMirror نفس الجهاز والـProfile mode والـFixtures وSHA-256 وتعريفات القياس وأعداد العينات في P02.3.

## 7. معايير الجودة النهائية للمقارنة

لا يُقبل قرار أفضلية CodeMirror بمجرد نجاح فتح WebView. يجب إثبات جميع الآتي:
- تطابق النص الخام حرفياً قبل/بعد التحرير والحفظ، بما في ذلك التشكيل العربي وcombining marks وEmoji وRTL/LTR.
- عدم فقد composing text أو تكراره مع Microsoft Keyboard، ثم توسيع IME عند توفرها.
- حفظ Snapshot النهائية ونجاح Autosave وفض تعارض content_version دون استبدال صامت.
- نجاح فتح/إغلاق/خلفية/عودة/إعادة إنشاء دون تسرب أحداث Session قديمة أو فقد نص.
- Offline load من assets محلية ورفض navigation غير المصرح به.
- قياسات p50/p95 للجاهزية والكتابة والإطارات والذاكرة وBridge، مع مقارنة عادلة بخط P02.3.
- لا تبديل للمحرر الإنتاجي ما لم تتفوق التجربة إجمالاً وتنجح بوابات النص والحفظ وIME، حتى لو كان الأداء الخام أفضل.

---

**الخلاصة:** أُغلقت مراجعة سجل القرارات P02.5. يبقى P03 محجوباً مؤقتاً بشرط ميداني صريح سابق، وليس بسبب فشل CI أو نقص في نتائج P02.3.
