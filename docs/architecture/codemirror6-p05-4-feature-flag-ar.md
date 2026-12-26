# P05.4 — Feature Flag and Route Selection

**الحالة:** تنفيذ P05.4 في الفرع research/codemirror6-integration-architecture-20261219، مع إبقاء CodeMirror معطلاً افتراضياً.

## اختيار سطح التحرير

تُحسم طريقة التحرير مرة واحدة عند إنشاء NoteMarkdownEditorScreen لكل جلسة:

- إذا حُقن NoteEditorHost صراحةً، يستخدم الاختبار هذا المضيف.
- وإلا، لا يُنشأ WebViewNoteEditorHost إلا عندما تسمح NoteEditorFeatureFlag بالبناء الحالي.
- في غير ذلك تكون قيمة المضيف null ويُعرض محرر Markdown الحالي المبني على TextField.

لا توجد إعدادات مستخدم أو Flags مستقلة تختار السطحين، ولا يُنشأ TextField لجسم الملاحظة عندما يكون Host نشطاً. يبقى العنوان والملخص وأدوات الشاشة في Flutter.

## تفعيل أجهزة الاختبار

المفتاح الوحيد لمسار جسم الملاحظة:

OBSERVANT_ENABLE_CODEMIRROR_EDITOR

القيمة الافتراضية false. للتشغيل على جهاز Android QA باستخدام Profile build:

```sh
flutter run --profile --dart-define=OBSERVANT_ENABLE_CODEMIRROR_EDITOR=true
```

أو لبناء APK اختباري:

```sh
flutter build apk --profile --dart-define=OBSERVANT_ENABLE_CODEMIRROR_EDITOR=true
```

تُعاد الشاشة تلقائياً إلى TextField في البناء الاعتيادي عند حذف المفتاح أو ضبطه على false. كما أن kReleaseMode يمنع التفعيل حتى عند تمرير المفتاح إلى Release build. يُرفض التفعيل كذلك على iOS والمنصات الأخرى إلى أن تُغلق بوابة P01 الخاصة بتلك المنصات؛ لذلك لا يغيّر هذا العمل محرر الإنتاج الافتراضي.

يحتوي التطبيق حالياً على ملف حساب محلي عام، وليس على هوية موثوقة أو قائمة سماح لحسابات QA. لذلك حدّ الاختبار هنا هو توزيع Debug/Profile build المفعّل على أجهزة الاختبار فقط؛ لا تدّعي هذه الآلية أنها تفويض حسابي أو حاجز أمني ضد مستخدم يملك نسخة اختبارية.

مفتاح OBSERVANT_ENABLE_CODEMIRROR_P01 الموجود في مكتبة الملاحظات يخص شاشة Spike التشخيصية المنفصلة لـP01، ولا يختار محرر جسم الملاحظة في المسار العادي.

## الرجوع الآمن إلى TextField

عند فشل التهيئة بعد تحميل بيانات الملاحظة، تعرض الشاشة سبب الفشل مع Retry وخياراً صريحاً للرجوع إلى TextField.

- إذا فشل Host قبل حدث Ready، يكون مصدر TextField هو Markdown الذي حُمّل من Repository.
- إذا ظل Host جاهزاً، تنتظر الشاشة أوامر المضيف وتطلب Snapshot نهائية؛ ولا تفصل CodeMirror قبل نجاح اللقطة.
- إذا تعطل Host بعد أن أصبح Ready وتعذرت اللقطة النهائية، تطلب الشاشة تأكيداً يوضح أن النسخة المتاحة هي آخر Markdown قبلته مرآة Flutter، وأن تعديلات لم يؤكدها Bridge قد لا تكون ضمنها.
- يُنفذ Flush للمرآة المقبولة أولاً. ثم تفصل الشاشة سطح Host من شجرة Flutter وتنتظر Post-frame callback يؤكد انتهاء الإطار الذي أزال WebView/PlatformView. بعد ذلك فقط تفعّل TextField؛ وتبدأ في الخلفية إلغاء اشتراك الأحداث وإغلاق جلسة المستند وإتلاف Host. لذلك لا يظهر محرران معاً حتى لو تأخر الإغلاق الأصلي. أخطاء التنظيف تُسجل تشخيصياً، ولا تعيد رسائل Host المتأخرة تعديل مرآة TextField لأن مستمع الأحداث يتحقق من هوية المضيف النشط.
- إذا فشل الحفظ، تبقى نسخة Markdown في نفس TextEditingController كحالة غير محفوظة، وتستمر حماية الإغلاق من فقدها.

لا يغيّر مسار الرجوع content_md أو مخطط SQLite، ولا ينشئ محررين على المستند نفسه. وبعد إعادة بناء التطبيق دون مفتاح التفعيل، تبدأ جلسات الملاحظات الجديدة باستخدام TextField افتراضياً.


## تحقق التنفيذ ونتائج CI — 22 ديسمبر 2026

**HEAD المتحقق:** `7209c0c6a8e36a56ba3ba0a6d4737bb233b7bb61`  
**PR:** #13 — Open / Draft / Unmerged  
**الفرع:** `research/codemirror6-integration-architecture-20261219`

| Workflow | Run | النتيجة | ما تحقق |
|---|---:|---|---|
| CodeMirror 6 spike validation | `51124748666` | Success | بناء Runtime والتحقق من Manifest/Hashes، اختبارات RTL/LTR، Dart format/analyze، **151 Node tests** و**198 targeted Dart tests** |
| Observant Notes - consolidated validation | `51124748687` | Success | Flutter analyze بلا Issues، P02.3 fixture/percentile checks، **698 Flutter tests** |
| Build Observant APK | `51124748622` | Success | جودة Flutter، Release ARM32، TextField baseline Profile، Renderer QA، وP05.4 Feature-Flag QA APKs |

### حزمة Android QA

بُني APK خاص بمسار P05.4 في Profile mode مع:

- Build define: `OBSERVANT_ENABLE_CODEMIRROR_EDITOR=true`.
- Android application ID: `com.example.observant.codemirror6featureqa`.
- Label: `Observant CodeMirror Feature QA`.
- Artifact: `Observant-CodeMirror-Feature-Flag-QA-32bit`.
- Artifact ID: **17574663699**.
- الحجم: **33,240,348 bytes**.
- تاريخ الانتهاء: **29 ديسمبر 2026، 17:46:50 UTC**.

[فتح Artifact في GitHub Actions](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51124748622/artifacts/17574663699)

Artifacts الأخرى في التشغيل نفسه: Release `17574718696`، TextField baseline `17573739680`، Renderer QA `17576536049`.

فُحصت Jobs وSteps وLogs للتشغيلات الثلاثة، وجميع Jobs اكتملت Success. نتائج Linux CI لا تثبت بعد سلوك WebView/IME على جهاز فعلي؛ يلزم تثبيت APK الاختباري وتشغيله على جهاز Android ضمن مصفوفة QA. يظل التفعيل الافتراضي مغلقاً، وRelease/iOS غير مدعومين بهذه البوابة.
