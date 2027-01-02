
# P14.2 — Local Mermaid Runtime

**الحالة:** تنفيذ الحزمة والتحميل الكسول والتحقق الآلي مكتمل. اختبار تشغيل المورد داخل WebView على جهاز Android فعلي ما زال قبولاً منفصلاً.

**التاريخ:** 31 ديسمبر 2026  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**نطاق P14.1 المعتمد:** أدلة Git المحفوظة فقط؛ Fixture Mermaid المثبت هو `flowchart TD`.

## القرار والتنفيذ

- تثبيت `mermaid@12.4.1` بإصدار محدد في `tool/codemirror6_spike/package.json` و`package-lock.json`. الترخيص MIT، ونسخة الترخيص مضمّنة ضمن أصول الحزمة.
- بناء Mermaid في ملف مستقل `generated/mermaid.runtime.js` بصيغة classic-script IIFE واحدة، مع تضمين الوحدات الديناميكية داخلياً. لا ESM imports، ولا chunks ثانوية، ولا CDN أو تحميل شبكة.
- حدود الحجم في البناء: 8 MiB خام و2 MiB gzip. القياس الفعلي: **5,513,607 bytes خام / 1,584,333 bytes gzip**.
- إضافة `generated/mermaid.LICENSE.txt` وضم ملفي Mermaid إلى manifest ذي SHA-256 وحجم بايتات.
- إضافة كاشف Lezer يقرأ `FencedCode` و`CodeInfo` ضمن `EditorView.visibleRanges`. لا يضيف Parser أو AST أو مصدر Markdown موازياً. لا يُفعّل إلا للـFence القياسي `mermaid`؛ لا تُرقّى aliases القديمة إلى Mermaid Runtime.
- إضافة `ViewPlugin` يطلب Runtime عند ظهور كتلة Mermaid في النطاق المرئي. الطلب مشترك أثناء التحميل، وغير متزامن، ولا يمنع تهيئة المحرر. فشل التحميل يسجل الحالة `unavailable` ويترك المصدر كما هو؛ لا تعديل للنص أو Revision.
- تهيئة Mermaid مع `startOnLoad: false` لمنع المسح التلقائي للصفحة. P14.2 لا تنفذ رسم المخطط بعد؛ واجهة الرسم وسياسة Sanitization ضمن P14.3.

## التحقق من الأصول والتحميل الكسول

- Flutter يتحقق عند بدء WebView من manifest ومن الأصول الأساسية الصغيرة فقط؛ لا يقرأ ملف Mermaid ذي 5.5 MiB عند فتح المحرر.
- Android يسمح بمسار Runtime محلي واحد محدد. عند طلبه، يعيد قراءة manifest من APK ويتحقق من هوية الحزمة وإصدارها ومجموعة الأصول الدقيقة، ثم يتحقق من الحجم وSHA-256 قبل تقديم bytes إلى WebView. أي اختلاف يعيد استجابة محظورة؛ لا يوجد fallback إلى شبكة.
- CSP القائمة `script-src 'self'` وقائمة موارد Android الدقيقة تبقيان الحد المسموح؛ لا تغيير لقارئ Flutter أو `mermaid_flutter`.
- أصول الحزمة الخمسة: `index.html`، `generated/editor.bundle.js`، `generated/editor.css`، `generated/mermaid.runtime.js`، `generated/mermaid.LICENSE.txt`.

## ملفات التنفيذ

- `tool/codemirror6_spike/package.json` و`package-lock.json`
- `tool/codemirror6_spike/build.mjs` و`verify-assets.mjs`
- `tool/codemirror6_spike/src/mermaid_runtime_entry.js`
- `tool/codemirror6_spike/src/mermaid_runtime_version.js`
- `tool/codemirror6_spike/src/mermaid_runtime_loader.js`
- `tool/codemirror6_spike/src/mermaid_runtime_extension.js`
- اختبارات Node للتحميل، إعادة المحاولة، توافق الإصدار، واكتشاف Lezer fence.
- `lib/features/notes/editor/host/note_editor_asset_manifest.dart` واختباراته.
- `android/app/src/main/kotlin/com/example/observant/NotesEditorWebViewPlatformView.kt`
- `pubspec.yaml` وملفات GitHub Actions وREADME الخاص بالـSpike.

## حدود التغيير

لم تتغير `NoteMarkdownRenderer` أو Flutter Reader أو `mermaid_flutter`، ولم تتغير Bridge أو NotesRepository أو SQLite/`content_md` أو TextField fallback. لا توجد كتابة إلى قاعدة البيانات ولا تبديل للمحرر الافتراضي.

## CI والقبول المتبقي

على كود التنفيذ الحالي اكتملت Workflows الثلاثة بنجاح: CodeMirror validation، Notes consolidated validation، وAndroid APK. شملت النتائج 344 اختبار Node، و249 اختبار Flutter مستهدف، و794 اختبار Flutter كامل، وتحليل/تنسيق Dart، وبناء ARM32 Release وكل QA APKs ورفع artifacts. أُجريت مزامنة lockfile ثم أعيدت Workflows؛ نتائج التشغيل النهائية موثقة في PR #13.

**حد القبول:** CI يثبت بناء الحزمة، صحة manifest/hash، واكتمال بناء Android؛ لا يثبت وحده أن WebView على جهاز المستخدم حمّل ونفّذ Runtime فعلياً. يلزم smoke test على جهاز Android قبل اعتبار قبول الجهاز منتهياً.

## ما بقي في P14

- **P14.3:** رسم Mermaid داخل المحرر، Sanitization، وحدود الرسم والأمان.
- **P14.4:** cache وإبطال نتائج الرسم القديمة بحراسة document/session/revision/block identity.
- **P14.5:** fallback وdiagnostics آمنة مع بقاء المصدر قابلاً للتحرير.

**الخلاصة:** P14.2 مكتمل على مستوى التنفيذ والتحقق الآلي؛ لا يعني ذلك اكتمال رسم Mermaid أو قبول الجهاز أو أي Production Cutover.
