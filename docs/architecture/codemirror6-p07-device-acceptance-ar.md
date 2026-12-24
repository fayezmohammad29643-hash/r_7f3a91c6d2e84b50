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
