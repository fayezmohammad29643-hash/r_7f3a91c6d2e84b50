# P07 — إجراء قبول Android على جهاز فعلي

**الحالة عند إنشاء الإجراء:** لم تُنفذ هذه المصفوفة بواسطة بيئة CI. هذا المستند بروتوكول قابل للتكرار، وليس تقرير PASS.

## حدود الأدلة

- اختبارات Node وDart/Flutter تثبت سلوك الوحدات والـHost والـWidget ضمن بيئة الاختبار.
- اختبار إعادة فتح SQLite يثبت استعادة آخر معاملة Commit مكتملة.
- Renderer QA APK يختبر إعادة إنشاء WebView بعد إنهاء Renderer؛ لا يثبت وحده حفظ NotesRepository أو SQLite.
- Force Stop/عملية التطبيق واختبار الإدخال الحقيقي يتطلبان جهاز Android متصلاً. لا يمكن استنتاج نتيجتهما من نجاح بناء APK.

## تجهيز الجهاز

سجل قبل البدء: الشركة والطراز؛ Android API level وإصدار النظام؛ إصدار Android System WebView/Chrome؛ Flutter build SHA واسم APK والـArtifact ID؛ لوحة المفاتيح وإصدارها؛ اتجاه اللغة ومقياس الخط ودقة الشاشة؛ اسم الحزمة المثبتة وميزة CodeMirror التي فُعّلت.

استخدم جهازاً يعمل بنظام Android API 26 أو أحدث لاختبار Renderer termination. يجب أن يكون APK مخصصاً للاختبار، وألا تُفعّل أدوات حقن الأعطال في إصدار الإنتاج.

## A. Flush / Route Pop

1. افتح ملاحظة موجودة في مسار CodeMirror QA.
2. سجل النص الأصلي، ثم اكتب تعديلاً عربياً/إنجليزياً مع Emoji.
3. اضغط Back فوراً بعد آخر تعديل.
4. يجب ألا يغلق المحرر قبل Snapshot النهائية ونجاح Repository save.
5. أعد فتح الملاحظة وقارن `content_md` حرفياً بالنص الأخير.
6. كرر مع IME composition نشطة، ثم نفّذ Back وتحقق من Blur قبل Snapshot.

**القبول:** لا خروج صامت؛ النص بعد إعادة الفتح يطابق آخر Snapshot أكدها مسار الحفظ.

## B. Lifecycle / IME

1. اكتب أثناء ظهور Gboard أو لوحة الشركة المصنّعة.
2. اختبر `inactive` عابراً بسبب التركيز/IME؛ لا يجب أن يقطع Composition.
3. انتقل فعلياً إلى الخلفية ثم عد إلى التطبيق.
4. تحقق من Blur/Flush/Resume health check.
5. كرر مع عربي مشكول ونص مختلط وروابط وEmoji ومحارف مركبة.

**القبول:** لا فقد أو تكرار محارف، ولا Snapshot من منتصف Composition، ولا فقد لتركيز المحرر بعد العودة.

## C. WebView Renderer termination

1. ثبّت Renderer QA APK من Artifact `Observant-CodeMirror-Renderer-QA-32bit` الخاص بتشغيل Android QA.
2. افتح سطح QA وانتظر جاهزية CodeMirror.
3. اكتب نصاً مميزاً وخذ Snapshot قبل التعطيل.
4. نفّذ Renderer termination من عنصر التحكم المخصص للاختبار.
5. انتظر إنشاء WebView/صفحة جديدة وعودة Host إلى Ready.
6. قارن النص المستعاد حرفياً مع آخر Mirror مؤكدة قبل التعطيل.
7. حاول إرسال حدث من الصفحة القديمة إن كانت أداة QA توفر ذلك؛ يجب رفضه.

**القبول:** استعادة آخر Mirror المقبولة، Editor ID جديد، عدم قبول أحداث الجيل القديم، وتسجيل Recovery PASS/FAIL مع بيانات الجهاز.

> Renderer QA APK يعزل اختبار WebView ولا يستخدم `NotesRepository`/SQLite؛ لا تستخدم نجاح هذا السيناريو كدليل على Force Stop أو RPO الدائم.

## D. Force Stop — قبل اكتمال Commit

1. استخدم بناء QA الذي يشغّل CodeMirror على مسار الملاحظة الفعلي المتصل بـ`NotesRepository`، وليس Renderer-only QA APK.
2. افتح ملاحظة موجودة وسجل النص الذي تم Commit له مسبقاً.
3. اكتب علامة نصية فريدة جديدة.
4. نفّذ Force Stop فوراً قبل ظهور حالة Saved/اكتمال الحفظ.
5. أعد تشغيل التطبيق وافتح الملاحظة نفسها.
6. سجل النص الذي استُعيد. المتوقع وفق ADR هو آخر Commit مكتمل، وقد لا تظهر العلامة الجديدة.

أمر ADB بعد تحديد package ID الصحيح من الجهاز:

```sh
adb shell am force-stop <observant.package.id>
```

لا تستخدم اسم حزمة مفترضاً؛ استخرج الاسم من APK المثبت/قائمة الحزم.

## E. Force Stop — بعد اكتمال Commit

1. اكتب علامة فريدة ثانية.
2. انتظر حالة Saved التي لا تظهر إلا بعد اكتمال Repository save.
3. نفّذ Force Stop ثم أعد تشغيل التطبيق.
4. افتح الملاحظة وقارن المصدر حرفياً.

**القبول:** العلامة التي سبقت اكتمال Commit لا تُعد مضمونة؛ العلامة التي تم تأكيد حفظها يجب أن تبقى بعد إعادة فتح التطبيق.

## F. Reload / ACK / Delayed messages

- Reload للصفحة المحلية بعد Ready: يجب إنشاء page generation وEditor ID جديدين واستعادة آخر Mirror.
- فقد ACK وACK المكرر وFIFO وOutbox overflow وSnapshot Fence: تغطيها اختبارات Node/Host الآلية؛ لا تحاول إثباتها بصرياً فقط.
- ChangeBatch متأخرة من الجيل القديم: يجب رفضها وعدم تغيير Mirror أو Repository.
- Crash قبل Commit وبعده: سجل كل حالة منفصلة ولا تدمجها في نتيجة واحدة.

## سجل النتائج — يُملأ بعد التنفيذ فقط

| الحالة | الجهاز/OS | النص قبل الحدث | النص بعد إعادة الفتح | النتيجة | الدليل |
|---|---|---|---|---|---|
| Route Pop سريع | Pending | Pending | Pending | Pending | Pending |
| IME / Lifecycle | Pending | Pending | Pending | Pending | Pending |
| Renderer termination | Pending | Pending | Pending | Pending | Pending |
| Reload | Pending | Pending | Pending | Pending | Pending |
| Force Stop قبل Commit | Pending | Pending | Pending | Pending | Pending |
| Force Stop بعد Commit | Pending | Pending | Pending | Pending | Pending |
| Crash قبل Commit | Pending | Pending | Pending | Pending | Pending |
| Crash بعد Commit | Pending | Pending | Pending | Pending | Pending |

## بوابة الإغلاق

لا تغلق P07 ميدانياً قبل تسجيل نتائج C وD وE على جهاز فعلي، وإرفاق نتائج A وB وF أو روابط CI المقابلة. أي حالة لم تُنفذ تبقى Pending؛ لا تستبدل Pending بعبارة PASS اعتماداً على توقع السلوك.


## نتائج قبول الجهاز — إفادة المالك (24 ديسمبر 2026)

أفاد مالك التطبيق بعد تثبيت نسخة Android وتنفيذ الاختبارات التالية بأن جميعها **نجحت**، ولم يلاحظ أي سلوك خاطئ:

| الحالة المنفذة | النتيجة المبلغ عنها |
|---|---|
| الرجوع إلى قائمة الملاحظات بعد الكتابة | PASS — إفادة المالك |
| الرجوع مباشرة بعد الكتابة دون انتظار | PASS — إفادة المالك |
| إغلاق التطبيق بعد انتظار 3 ثوانٍ ثم إعادة فتحه | PASS — إفادة المالك |
| إيقاف التطبيق مباشرة بعد الكتابة ثم إعادة فتحه | PASS — إفادة المالك |
| فتح وإغلاق لوحة المفاتيح أثناء التحرير | PASS — إفادة المالك |
| إرسال التطبيق للخلفية ثم العودة | PASS — إفادة المالك |
| تعطل المحرر وإعادة تحميله (اختبار متقدم) | PASS — إفادة المالك |

**ملاحظات المالك:** «لم يظهر اي شيء خاطئ».

### حدود ما تثبته هذه الإفادة

- هذه نتائج قبول يدوي أبلغ عنها المالك، وليست سجلات جهاز مستقلة أو تسجيل شاشة أو تقريراً آلياً قابلاً لإعادة التدقيق.
- لم يُسجل بعد طراز الجهاز وإصدار Android/WebView واسم APK/Artifact المستخدم لكل سيناريو.
- أكد المالك لاحقاً أن حالة «تم الحفظ / Saved» ظهرت **قبل** إيقاف التطبيق في اختبار الإغلاق بعد الانتظار 3 ثوانٍ، ثم أعاد فتح التطبيق وتأكد من نجاح الاختبار. لذلك تُسجل حالة **E — Force Stop after completed Repository save: PASS (owner-reported)**.
- يظل اختبار الإيقاف الفوري بعد الكتابة مسجلاً كنجاح عام حسب إفادة المالك، لكن لا توجد إفادة تحدد هل نُفذ قبل ظهور Saved؛ لذلك لا نرفعه إلى **D — Force Stop before Commit**.
- اختبار تعطل المحرر وإعادة تحميله ناجح حسب إفادة المالك، لكن Artifact/QA APK المستخدم غير محدد؛ لذلك يبقى تطابقه مع بروتوكول Renderer QA الرسمي غير مثبت.
- لم تُسجل حالتا Crash قبل Commit وبعده كلٌ على حدة.

### الحالة بعد التأكيد

**OWNER-REPORTED DEVICE SMOKE TESTS: PASS. E — FORCE STOP AFTER SAVED: PASS (OWNER-REPORTED). P07 FINAL ACCEPTANCE: PENDING.**

أُغلق دليل سيناريو Force Stop بعد اكتمال الحفظ الدائم وفق تأكيد المالك. لا تزال بوابة P07 النهائية مفتوحة حتى يتحدد ما إذا كان الإيقاف الفوري قد وقع قبل Saved (لتصنيف D)، ويتحدد Artifact المستخدم في اختبار Renderer (C)، وتُفصل حالات Crash قبل/بعد Commit إذا كانت مطلوبة ضمن نطاق القبول. لا تُستنتج هذه النتائج من النجاح العام للاختبارات.

### تحديث تأكيد نسخة Renderer QA — 24 ديسمبر 2026

أكد المالك أن اختبار تعطل المحرر وإعادة تحميله نُفذ باستخدام **نسخة Renderer QA المخصصة**. لذلك يُصنف السيناريو **C — Renderer termination/recovery: PASS (owner-reported, Renderer QA APK confirmed)**، مع بقاء حدود الدليل كما هي: إفادة المالك وليست سجلاً مستقلاً أو تغطية لأجهزة متعددة. كما أن Renderer QA APK لا يستخدم NotesRepository/SQLite ولا يثبت استمرارية الحفظ.

لا يغيّر هذا التأكيد حالة **D — Force Stop before Commit**؛ إذ لم يؤكد المالك أن الإيقاف الفوري حدث قبل ظهور Saved. وتبقى حالتا Crash قبل Commit وبعده غير موثقتين كلٌ على حدة. حالة E بعد ظهور Saved تبقى PASS (owner-reported).

**الحالة:** C = PASS (owner-reported); E = PASS (owner-reported); D = Pending/unclassified; Crash before/after Commit = Pending. لذلك **P07 FINAL ACCEPTANCE لا تزال PENDING**.


## حسم تصنيف الإيقاف الفوري ومراجعة بوابة الإغلاق — 24 ديسمبر 2026

أوضح المالك أنه لا يتذكر ترتيب ظهور Saved في اختبار الإيقاف الفوري، لكنه يرجح أن الرسالة ظهرت أولاً وأنها ظهرت بسرعة. لذلك لا يُصنف هذا الاختبار على أنه **D — Force Stop before Commit**. يسجل كإفادة إضافية مرجح أنها بعد الحفظ، دون اعتباره دليلاً مستقلاً على التوقيت. يظل اختبار **E** مثبتاً بصورة أوضح من الجولة التي انتظر فيها المالك 3 ثوانٍ، وشاهد Saved، ثم نفّذ Force Stop وأعاد فتح الملاحظة بنجاح.

### مصفوفة الحالة المحدثة

| السيناريو | الحالة المسجلة | أساس التصنيف |
|---|---|---|
| A — Route Pop / الرجوع بعد الكتابة | PASS — owner-reported | إفادة نجاح الرجوع الفوري والعادي؛ CI يغطي Flush Fence |
| B — Lifecycle / IME | PASS — owner-reported | إفادة نجاح فتح/إغلاق لوحة المفاتيح والخلفية/العودة |
| C — Renderer termination | PASS — owner-reported | تأكيد استخدام Renderer QA APK |
| F — Reload / recovery | PASS — owner-reported | إفادة نجاح التعطل/إعادة التحميل ضمن Renderer QA |
| E — Force Stop بعد Commit | PASS — owner-reported | Saved ظهر بعد انتظار 3 ثوانٍ قبل Force Stop، ثم نجحت إعادة الفتح |
| الإيقاف الفوري بعد الكتابة | مرجح أنه بعد Saved؛ غير محسوم | ذاكرة المالك لا تثبت الترتيب؛ لا يُحتسب D |
| D — Force Stop قبل Commit | PENDING | لا يوجد تنفيذ مؤكد قبل Saved |
| Crash قبل Commit | PENDING | لم يُنفذ/يوثق كسيناريو مستقل |
| Crash بعد Commit | PENDING | لم يُنفذ/يوثق كسيناريو مستقل؛ لا يستبدل به اختبار Force Stop |

### أدلة CI على كود P07

- [Notes consolidated validation — run 51578932071](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51578932071): Success؛ Format، تحليل التطبيق كاملاً، واختبارات Flutter الكاملة.
- [Android APK build — run 51578933147](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51578933147): Success؛ Release وRenderer QA وCodeMirror Feature-Flag QA artifacts رُفعت بنجاح. Renderer QA artifact ID: `17766505394`.
- [CodeMirror spike validation — run 51578932082](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51578932082): Success؛ RTL/LTR وprotocol وDart bridge/revision/lifecycle/host tests.

**قرار الإغلاق:** لا تُعلن P07 مكتملة بعد. تم حسم هوية اختبار Renderer وتوثيق نجاح A/B/C/E/F وفق إفادة المالك وCI، لكن D واختباري Crash قبل/بعد Commit ما زالت Pending. لا يمكن لبيئة GitHub تنفيذ Force Stop أو قتل عملية التطبيق على جهاز المالك نيابة عنه. لا يبدأ P08 قبل استكمال هذه الحالات أو اعتماد تغيير صريح لنطاق القبول؛ ولا يُخفّض معيار القبول لمجرد إغلاق المرحلة.

---

## قرار المالك النهائي — تعديل نطاق قبول P07 — 24 ديسمبر 2026

**P07 FINAL ACCEPTANCE: CLOSED BY OWNER-APPROVED SCOPE CHANGE.**

أصدر مالك المشروع قراراً بإخراج اختبارات Force Stop وCrash لعملية Android قبل/بعد SQLite Commit من نطاق إغلاق P07، وحذف شيفرتها ومتحكمها وخطوات بنائها من CI. هذا **إعفاء من النطاق (WAIVED)** وليس PASS لهذه الحالات؛ لم تُنفذ حالات Instrumentation الأربع.

| السيناريو | الحالة النهائية بعد قرار المالك | توضيح الدليل |
|---|---|---|
| A — Route Pop / Flush | PASS — owner-reported + automated coverage | لا تغيير في نطاقه |
| B — Lifecycle / IME | PASS — owner-reported | لا تغيير في نطاقه |
| C — WebView Renderer termination/recovery | PASS — owner-reported، Renderer QA APK confirmed | يبقى مستقلاً عن قتل عملية التطبيق |
| F — Reload / Mirror recovery | PASS — owner-reported + automated coverage | يبقى ضمن النطاق |
| E — Force Stop بعد Commit | WAIVED / OUT OF SCOPE | توجد إفادة يدوية تاريخية في سجل الإصدارات السابق؛ لم يعد السيناريو جزءاً من معايير القبول الحالية ولا يُسجل PASS في هذه المراجعة |
| D — Force Stop قبل Commit | WAIVED / NOT RUN | لا توجد نتيجة PASS؛ لا يعود شرطاً للإغلاق |
| Crash قبل Commit | WAIVED / NOT RUN | لا توجد نتيجة PASS؛ لا يعود شرطاً للإغلاق |
| Crash بعد Commit | WAIVED / NOT RUN | لا توجد نتيجة PASS؛ لا يعود شرطاً للإغلاق |

### حدود القبول بعد القرار

- اختبار WebView Renderer termination/recreation يظل ضرورياً ولا يستبدل باختبار قتل عملية Android.
- تظل اختبارات Flush Fence وOutbox/ACK وSnapshot/Reload والاختبارات العادية لـRepository/SQLite/Autosave قائمة.
- يظل ضمان الاسترداد الدائم هو آخر Commit ناجح في `note_pages.content_md`. لا يضيف هذا القرار ضماناً ضد فقد التغييرات غير الملتزمة، ولا يضيف Journal.
- تم حذف Android process instrumentation controller وAPK المحاكي ومسار CI المرتبط به. بقي P07 ARM32 QA لاختبارات Repository/Autosave وRenderer.
- فشل التشغيل #51602881483 كان بسبب `adb: device offline` أثناء إقلاع المحاكي، قبل تنفيذ حالات الاختبار؛ لا يُفسر كفشل وظيفي في SQLite ولا كنتيجة PASS.
- Artifact #17776604726 احتوى APKs/metadata ولم يحتوِ JUnit test results؛ لا يُعتمد كسجل نجاح للاختبارات المحذوفة.

**الأثر على التسلسل:** أُغلقت P07 وفق نطاق القبول المعدل بقرار المالك. أصبح بدء P08 مسموحاً في طلب منفصل؛ لم تُنفذ P08 في هذا التغيير.

