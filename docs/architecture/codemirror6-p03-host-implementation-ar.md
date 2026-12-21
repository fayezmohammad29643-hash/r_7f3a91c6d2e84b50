# P03 — تنفيذ طبقة NoteEditorHost وحزمة CodeMirror المحلية

**الحالة:** P03.1 وP03.2 مكتملتان على HEAD السابق؛ أضيف تنفيذ P03.3 Lifecycle واختباراته إلى الفرع. تظل بوابة P03.3 مشروطة بتحقق Android renderer الفعلي، ولا يُعلن اكتمال P03 قبل P03.4 وP03.5 واختبارات الأجهزة.
**النطاق:** عقد Host اختياري وطبقة أصول WebView محلية ذات إصدار وبصمات؛ لا تغيير في مخطط SQLite أو ملكية التخزين الدائم.
**بوابة الدخول:** اعتمدنا تأكيد المالك في 21 ديسمبر 2026 أن سيناريوهات P01.4 اكتملت بنجاح، بما فيها دورات الفتح والإغلاق ونجاح Snapshot النهائي.

## 1. P03.1 — عقد المضيف والتكامل الاختياري

- `note_editor_host.dart`: عقد مستقل للأوامر والأحداث وفتح/إغلاق المستند وSnapshot، ولا يكشف WebViewController.
- `fake_note_editor_host.dart`: تنفيذ ذاكرة حتمي لاختبارات Widget وحالات الجلسة.
- `webview_note_editor_host.dart`: مضيف Flutter WebView محلي، ينتظر JavaScript `ready` ثم `initialized` قبل إعلان جاهزية المحرر.
- `note_editor_host_security.dart`: سياسة تنقل محلية، Allowlist لأنواع الرسائل، وحدود أحجام الرسائل والمستندات.
- `note_editor_host_view.dart`: محول واجهة لا يتعامل مع Platform Controller.
- `NoteMarkdownEditorScreen` يقبل Host اختيارياً؛ عند عدم تمرير Host يستمر مسار TextField الحالي. CodeMirror لم يصبح المحرر الافتراضي للمستخدمين.
- عند حقن Host، تعكس الشاشة أحداث تغييرات المحرر وتطلب Snapshot/Flush عند حدود الحفظ ودورة الحياة.

## 2. P03.2 — حزمة أصول محلية ذات إصدار

**هوية التشغيل:** `assets/notes_editor/codemirror6/` بدلاً من `assets/codemirror6_spike/`. يبقى مصدر JavaScript في `tool/codemirror6_spike/` لتطوير Spike الحالي دون إنشاء مشروع JavaScript موازٍ.

- `index.html` نقطة دخول Flutter المتتبعة، وتحمل عنوان Observant Markdown Editor، وتحافظ على CSP مغلقة افتراضياً.
- `generated/editor.bundle.js` و`generated/editor.css` يبنيهما Vite في المسار المحايد الجديد.
- `manifest.json` يولّد آلياً دون timestamp أو مسارات جهاز، ويحمل schemaVersion وprotocolVersion وهوية الحزمة وإصدارها، وحجم كل ملف وبصمة SHA-256.
- `npm ci` هو مسار تثبيت الاعتماديات؛ `npm run build` يبني الملفات والـManifest؛ `npm run verify:assets` يتحقق من قائمة الأصول الثابتة، الإصدارات، الأحجام، البصمات، مراجع HTML المحلية، وقيود CSP.
- `.gitignore` يستبعد المخرجات المولدة فقط؛ ملفات JS/CSS المترجمة والـManifest لا تُحرر يدوياً ولا تُحفظ كنسخ مشتقة داخل Git.
- يسجل `pubspec.yaml` مجلد الحزمة المحايد. يجب بناء الحزمة والتحقق منها قبل أوامر Flutter في CI.
- يتحقق WebView Host مرة أخرى من Manifest وبصمات الملفات عبر Flutter AssetBundle قبل ضبط WebView أو تحميل HTML، ويرفض الفشل برسالة `local_asset_manifest_invalid`. قائمة المسارات المسموح بها مدمجة في Dart ولا يسمح الـManifest بقراءة مسار اعتباطي.

## 3. P03.3 — Lifecycle Ownership

### الفجوات المثبتة قبل التعديل

- كان المضيف ينشئ WebViewController واحداً مباشرة، دون حد قابل للحقن لاختبارات دورة حياة صفحة WebView نفسها.
- لم تكن هناك Generation منفصلة لعمر الصفحة؛ لذلك لم يكن Callback من Controller أقدم قابلاً للتمييز بعد إعادة تحميل الصفحة.
- أخطاء موارد WebView كانت تُعامل كلها كفشل تحميل عام دون ترشيح أخطاء الإطار الرئيسي.
- لم تكن الصفحة تُعاد تهيئتها بعد فشل تحميل رئيسي، ولم يكن هناك فحص صحة بعد عودة التطبيق من الخلفية.
- closeDocument كان يمحو حالة Dart فقط، ويترك EditorView ومحتوى الجلسة في JavaScript.
- لم توجد عملية صريحة لتدمير EditorView، أو حارس يمنع إنشاء EditorView أخرى عند إعادة تنفيذ Bundle في سياق الصفحة نفسه.
- الاختبارات القائمة كانت تستعمل Fake Host للشاشة، ولم تختبر WebView Host نفسه تحت تحميل فاشل أو Callback قديم.

### ما نُفّذ

- أضيف note_editor_webview_driver.dart كحد رفيع قابل للحقن حول WebViewController؛ لا يُكشف Controller من NoteEditorHost.
- فصلت أجيال عمر المضيف والصفحة والمستند. كل Callback يحمل Host/Page generation، وكل مستند يحصل على Editor ID جديد؛ كما تتلقى كل صفحة WebView مستبدلة Editor ID جديداً حتى لو استُعيد المستند نفسه. أي رسالة من صفحة قديمة أو Editor ID سابق تُهمل.
- أصبح initialize() idempotent ويُشارك Future التهيئة المتزامنة. لا يُعلن editorReady إلا بعد ready من الصفحة ثم initialized للمستند.
- تظل الأوامر وعمليات Snapshot وReplace مقيدة بـisReady، مع إسقاط طلبات Snapshot المعلقة عند استبدال/فشل الجلسة.
- يرشح Driver أخطاء onWebResourceError إلى أخطاء الإطار الرئيسي فقط، ويعيد إنشاء WebView بمفتاح جديد عند فشل التحميل الرئيسي أو إعادة تحميل الصفحة بعد بدء الجلسة. المحاولات محدودة بإعادة تلقائية واحدة لتجنب حلقة إعادة تشغيل.
- يحتفظ المضيف بآخر Markdown وRevision تم قبول Changes الخاصة بهما في Dart؛ عند إعادة الصفحة يرسل المضيف هذه المرآة إلى Editor ID جديد، بدلاً من تهيئة المحرر بنص فارغ. وعند نفاد إعادة المحاولة التلقائية، يتيح Retry إنشاء Controller جديد، وتعيد الشاشة إرسال `_body.text` الحالي دون إعادة قراءة نسخة SQLite الأقدم.
- عند resumed تنفذ الشاشة handleAppResume()؛ يجري المضيف health check محلياً ويعيد إنشاء الصفحة عند عدم استجابتها.
- closeDocument يمسح مستند CodeMirror ومعرّف جلسته، وdispose يستدعي disposeEditor لتدمير EditorView وإيقاف heartbeat. فتح مستند آخر يعيد استخدام الصفحة نفسها مع Editor ID جديد ولا ينشئ WebView/EditorView ثانية.
- أصبحت Changes تُطبق على نسخة مؤقتة ثم تُعتمد ذرياً بعد التحقق من كامل الدفعة، حتى لا تتلوث مرآة التعافي عند وصول دفعة غير صالحة.
- أضيف حارس JavaScript ensureSingletonRuntime واختبارات Node لإثبات عدم إنشاء EditorView ثانية في سياق الصفحة نفسه.

### ربط Android Renderer وتنفيذ الاستعادة

- أضيف Android PlatformView مخصصاً للمحرر بدلاً من الاعتماد على واجهة webview_flutter_android العامة، لأنها لا تعرض onRenderProcessGone إلى Dart. يسجل MainActivity مصنع المنصة؛ وتبقى واجهة المضيف Dart محايدة ولا تكشف WebView أو MethodChannel.
- يراقب Native WebViewClient الإطار الرئيسي ويعترض موارد الحزمة المحلية من Flutter AssetManager وفق allowlist ثابتة. لا يُسمح بالتنقل إلى أصل أو مسار خارج الحزمة.
- يعيد Native callback `onRendererGone` نتيجة Android إلى Driver؛ ثم يبدل Host Driver/PlatformView بمفتاح جديد، ويزيل الـWebView القديمة ويدمرها. ينشأ WebView جديدة ولا يعاد استخدام كائن Renderer المنتهي. يدعم callback API 26+؛ وما دون ذلك يبقى مسار health check عند العودة إلى foreground.
- يرسل Host آخر Markdown/Revision تم قبولهما من أحداث CodeMirror إلى الصفحة الجديدة، ويغير Editor ID، ولا يرفع حالة Ready حتى تأكيد `initialized` من Runtime الجديدة.
- يركب سطح AndroidView أثناء حالة التحميل أيضاً؛ إذ يجب أن تنشأ PlatformView قبل أن يستطيع Driver تحميل ملف HTML المحلي.
- أضيف اختبار QA مستقل يعمل عبر `tool/codemirror6_spike/renderer_lifecycle_qa_main.dart`، ويستعمل معرّف تطبيق منفصلاً. زر المحاكاة متاح فقط في APK debuggable وعلى API 26+، ويستعمل `chrome://crash` لاختبار إشعار Renderer الأصلي. شاشة QA لا تقرأ أو تكتب NotesRepository أو SQLite، ولا تغير إعداد المحرر الافتراضي.
- يجب تسجيل Snapshot مرجعي قبل التعطيل، ثم مقارنة النص المستعاد به بعد إعادة الإنشاء. هذا الاختبار يثبت استعادة المرآة التي وصلت إلى Dart؛ لا يثبت حفظ نص لم يرسل CodeMirror عنه أي حدث أو لم يصل إلى المضيف بعد.

### ما تبقى بعد التنفيذ البرمجي

- **تحقق الجهاز الفعلي:** تجربة APK QA على Android API 26+، ولا سيما Android 11، والتأكد من ظهور RECOVERY PASS بعد محاكاة Renderer، ثم تكرار السيناريو والتحقق من background/resume. هذه النتيجة تحتاج الهاتف ولا يمكن استنتاجها من Fake Driver أو بناء CI.
- P03.4: مراجعة Security Boundary مستقلة واختبارات navigation/bridge/HTML policy.
- P03.5: عقد Theme/Layout/keyboard resize وإعدادات اللغة والثيم.
- لا يتم تفعيل CodeMirror للمستخدمين افتراضياً قبل اجتياز جميع بوابات P03 واختبارات الأجهزة ومراجعة قرار المنتج.

## 5. اختبارات القبول المضافة

- webview_note_editor_host_test.dart: تهيئة idempotent، readiness gating، تبديل المستند دون إنشاء WebView ثانية، رفض الأحداث القديمة وبعد Dispose، تعافي main-frame failure وحدث renderer-gone الأصلي مع استعادة آخر مرآة وEditor ID جديد، تقاعد Snapshot المعلقة، health check عند Resume، تنظيف close/dispose، وحدّ إعادة المحاولة التلقائية مع السماح بإعادة Retry صريحة.
- Android CI: تجميع Android PlatformView الأصلي ونسخة QA منفصلة ARM32 تتضمن زر محاكاة انتهاء Renderer؛ نجاح CI يثبت التجميع والاختبارات فقط ولا يثبت تجربة WebView على جهاز.
- note_markdown_editor_screen_test.dart: يثبت أن Retry بعد فشل Host يعيد أحدث Markdown معتمدة في ذاكرة الشاشة بدلاً من استبدالها بنسخة قاعدة البيانات الأقدم.
- runtime_singleton.test.js: يمنع إنشاء Runtime ثانية لنفس الصفحة والبروتوكول ويفرغ Runtime غير المتوافق قبل استبداله.
- note_markdown_editor_screen_test.dart: يثبت تمرير App Resume إلى Host الاختياري.
- اختبارات Node/Dart وFlutter والتحليل وبناء APK تظل أدلة CI المطلوبة لكل Commit.

**القرار:** تنفيذ P03.3 يغطي ملكية صفحة WebView والأحداث وإعادة التحميل وإعادة تهيئة الصفحة مع الحفاظ على آخر Mirror مقبولة. لا يثبت بعد الكشف الأصلي الفوري عن Renderer termination ولا اجتياز اختبارات Android WebView على جهاز فعلي، ولذلك لا يساوي اكتمال P03.
