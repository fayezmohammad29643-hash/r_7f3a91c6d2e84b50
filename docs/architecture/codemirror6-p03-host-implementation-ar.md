# P03 — تنفيذ طبقة NoteEditorHost وحزمة CodeMirror المحلية

**الحالة:** تنفيذ P03.1–P03.5 واختبارات CI مكتملة. أُغلق الاختبار الميداني للحزمة P03 بتأكيد المالك بتاريخ 22 ديسمبر 2026؛ ونتيجة P03.3 السابقة موثقة كتأكيد مالك RECOVERY PASS. هذا توثيق إغلاق مالك المشروع، وليس تدقيقًا مستقلاً بسجل فيديو أو مصفوفة OEM متعددة الأجهزة. لا تُستنتج تغطية أجهزة أو لوحات مفاتيح لم تُسجل.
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
- يجب تسجيل Snapshot مرجعي قبل التعطيل، ثم مقارنة النص المستعاد به بعد إعادة الإنشاء. هذا الاختبار يثبت استعادة المرآة التي وصلت إلى Dart؛ لا يثبت حفظ نص لم يرسل CodeMirror عنه أي حدث أو لم يصل إلى المضيف بعد. أكد المالك نتيجة RECOVERY PASS على جهاز فعلي؛ لا يوجد في المستودع تسجيل مستقل أو إثبات تغطية OEM إضافية.

## 4. P03.4 — Security Boundary

- **CSP:** `verify-assets.mjs` يفرض توجيهات CSP ومصادرها المسموحة حرفياً، ويرفض التوجيهات المكررة أو المصادر الإضافية؛ تُمنع الشبكة والـFrames والـObjects والـForms والـremote images/fonts والـinline scripts و`unsafe-eval`.
- **Navigation:** Flutter يسمح بعنوان نقطة الدخول المحلية المحددة كـmain frame فقط. Android يطبق Origin/Path allowlist مستقلة على التنقل الرئيسي والموارد الفرعية، ويرفض credentials وports وquery/fragment والتلاعب بالمسارات.
- **Android WebView:** تعطيل network loads وfile/content access وfile-URL cross-origin access وmixed content والنوافذ المنبثقة. واجهة JavaScript الأصلية محدودة برسالة `postMessage(String)` ذات حد حجم، ولا تعرض Native command API عامة.
- **Bridge:** التحقق من protocol/type/exact keys وهوية Editor ID وأرقام Revision وUTF-16 Changes غير المتداخلة وحدود Selection وSnapshot correlation ومعرفات Error. تُرفض الرسائل غير الصالحة دون تعديل المرآة المقبولة أو تسجيل نص المستند.
- **Markdown:** يظل CodeMirror محرراً لمصدر Markdown؛ يعرض Flutter raw HTML nodes كنص غير منفذ، مع Regression Test على `<script>`.
- **حدود التخزين:** لم يتغير NotesRepository أو SQLite أو `content_md`. يبقى TextField المسار الإنتاجي الافتراضي وCodeMirror خلف Host الاختياري.
- اجتازت اختبارات CSP/الأصول وNavigation/Bridge والتحليل والاختبارات المستهدفة. أُغلق اختبار Security smoke الميداني على جهاز Android بتأكيد مالك المشروع في 22 ديسمبر 2026؛ لا يتضمن المستودع تسجيلًا مستقلًا أو نتائج مفصلة لكل حالة.

## 5. P03.5 — Theme and Layout Contract

### عقد العرض المحدود

- أضيف `note_editor_presentation.dart` بوصفه DTO مستقلاً ومحدوداً؛ يحمل السطوع، Locale/Language Tag، اتجاه fallback، حجم النص، تباعد الأسطر، عائلة خط من Allowlist، لوحة ألوان Hex، أبعاد مساحة WebView، DPR، Safe Area Insets، وKeyboard View Insets/visibility.
- لا يقبل العقد CSS أو HTML أو أسماء Classes أو مسارات. تتحقق Dart وJavaScript من مجموعة المفاتيح الدقيقة، الأنواع، القيم والحدود الرقمية/اللغوية/اللونية قبل استعمالها.
- يقرأ Flutter قيم `ThemeData` و`ColorScheme` و`Localizations` و`Directionality` و`MediaQuery.textScaler`، إضافة إلى القياسات الفعلية التي يوفرها `LayoutBuilder`.

### تحديث Theme دون إعادة إنشاء المحرر

- أضيف `NoteEditorHost.updatePresentation` إلى العقد. يخزن WebView Host أحدث Presentation حتى قبل جاهزية الصفحة، ويرسلها مع Initialize. بعد الجاهزية يرسل تحديثاً محدوداً عبر `setPresentation`.
- يستخدم CodeMirror `Compartment` واحداً يجمع Theme وContent Attributes الدلالية. إعادة الضبط ترسل Transaction تعيد تهيئة Extensions الخاصة بالمظهر واللغة/الاتجاه؛ لا تعيد إنشاء EditorView أو تستبدل محتوى المستند أو Selection أو History، وتُختبر المحافظة على حقول StateField مستقلة.
- يبقى خط RTL/LTR التلقائي لكل سطر قائماً، بينما يتغير اتجاه fallback والـ`lang` وفق Locale/Directionality من Flutter.
- أزيل اعتماد Spike على ارتفاع `60vh`؛ أصبحت مساحة الصفحة والمحرر تملأ الحاوية المحدودة، ويظل التمرير داخل CodeMirror. يراقب JavaScript الحاوية و`visualViewport` عبر ResizeObserver، ثم يطلب `EditorView.requestMeasure()` في Animation Frame واحد مع إزالة المراقبين عند Dispose.

### هندسة Flutter والكيبورد

- يرسل `NoteMarkdownEditorScreen` تغييرات Theme/Locale/Directionality/Scale من `didChangeDependencies`، ويرسل العرض والارتفاع الفعليين من `LayoutBuilder`. التحديثات متسلسلة، وتُهمل القيم القديمة قبل وصولها للمضيف.
- يصرح Scaffold بـ`resizeToAvoidBottomInset: true`، ويحد SafeArea مساحة المحتوى، ويُقص سطح WebView داخل `ClipRect` و`SizedBox.expand`. يمرر Host إعدادات لوحة المفاتيح وSafe Area من لقطة `MediaQuery` على مستوى الشاشة؛ لا يعتمد على سياق Body الذي قد يزيل Scaffold منه viewInsets بعد تطبيق resize. العنوان والملخص وToolbar تبقى عناصر Flutter خارج WebView. رأس الصفحة قابل للتمرير ويخصص مساحة محرر لا تقل عن 120 logical px عندما تسمح القيود، لتجنب overflow عند فتح IME أو تكبير النص.
- Android Manifest يحتفظ بـ`windowSoftInputMode="adjustResize"`; ولا يضيف WebView Safe Padding ثانية، لأن Flutter يملك Safe Area. تُرسل Insets إلى طبقة العرض للقياس والتشخيص، بينما تحدد قيود Flutter الحجم المرئي الفعلي.
- لا يبدل تغيير Theme الجلسة أو Editor ID ولا يطلب Snapshot/إعادة فتح مستند ولا يكتب إلى Repository/SQLite.

### الاختبارات

- Node: التحقق من المخطط الدقيق ورفض حقول إضافية، Locale/font/CSS غير آمنة، والقيم غير المحدودة؛ واختبار إعادة تهيئة Compartment مع الحفاظ على هوية النص وموضع Selection.
- Dart: تحويل Theme/Locale/RTL/TextScaler/Safe Area/IME إلى العقد والتحقق من حدود الحجم/DPR/Insets.
- WebView Host: التأكد من إرسال Default Presentation عند Initialize ومن إرسال التحديثات اللاحقة دون إعادة إنشاء WebView أو إنهاء جلسة المستند.
- Screen: تغيير Theme وLocale وحجم النص وKeyboard Insets في Widget Test، والتحقق من استمرار المحرر وToolbar وتقلص مساحة WebView، وعدم overflow عند مساحة Body قصيرة. تُختبر Locale العربية مع Material/Cupertino localization delegates، وتُقرأ أبعاد MediaQuery الفعلية دون افتراض ارتفاع Spike ثابت.
- هذه اختبارات كود/Widget/CI؛ لا تدعي إثبات سلوك Gboard أو اختيار IME أو مقابض التحديد أو OEM-specific resize على هاتف فعلي.

### نتيجة الاختبار الميداني — إغلاق 22 ديسمبر 2026

- **P03.3 Renderer recovery:** أكد المالك نتيجة RECOVERY PASS على جهاز فعلي، كما هو مسجل في وصف PR #13 وسجل التنفيذ. لا يوجد تسجيل مستقل مرفق ولا دليل لتغطية جميع أجهزة Android/OEM.
- **P03.4 Security smoke:** أكد المالك إغلاق الاختبار الأمني الميداني المتبقي. اجتازت بوابات CSP/Navigation/Bridge الآلية؛ ولا تُرفق في المستودع سجلات تفصيلية لكل محاولة عدائية أو تسجيل شاشة.
- **P03.5 Theme and Layout:** أكد المالك إغلاق اختبار الجهاز المتبقي المرتبط بالمظهر واللغة/الاتجاه ولوحة المفاتيح وIME وSafe Areas وتغير القياس/الحجم. تغطية الاختبار خارج CI، ولا يوجد في المستودع جدول نتائج مفصل لكل جهاز/لوحة مفاتيح.
- **تصنيف الإغلاق:** OWNER-CONFIRMED CLOSED للحزمة P03. هذا التصنيف يثبت اعتماد المالك للإغلاق، ولا يساوي تدقيقًا مستقلاً أو ضمانًا لتوافق شامل مع جميع OEMs.
- لا يغلق هذا P06/P15، ولا يفعّل CodeMirror افتراضيًا للمستخدمين.

## 6. اختبارات القبول المضافة

- webview_note_editor_host_test.dart: تهيئة idempotent، readiness gating، تبديل المستند دون إنشاء WebView ثانية، رفض الأحداث القديمة وبعد Dispose، تعافي main-frame failure وحدث renderer-gone الأصلي مع استعادة آخر مرآة وEditor ID جديد، تقاعد Snapshot المعلقة، health check عند Resume، تنظيف close/dispose، وحدّ إعادة المحاولة التلقائية مع السماح بإعادة Retry صريحة.
- Android CI: تجميع Android PlatformView الأصلي ونسخة QA منفصلة ARM32 تتضمن زر محاكاة انتهاء Renderer؛ نجاح CI يثبت التجميع والاختبارات فقط ولا يثبت تجربة WebView على جهاز.
- note_markdown_editor_screen_test.dart: يثبت أن Retry بعد فشل Host يعيد أحدث Markdown معتمدة في ذاكرة الشاشة بدلاً من استبدالها بنسخة قاعدة البيانات الأقدم.
- runtime_singleton.test.js: يمنع إنشاء Runtime ثانية لنفس الصفحة والبروتوكول ويفرغ Runtime غير المتوافق قبل استبداله.
- note_markdown_editor_screen_test.dart: يثبت تمرير App Resume إلى Host الاختياري.
- اختبارات Node/Dart وFlutter والتحليل وبناء APK تظل أدلة CI المطلوبة لكل Commit.

**القرار:** P03.1–P03.5 مكتملة من ناحية التنفيذ والتحقق الآلي على الفرع المرجعي. أُغلق الاختبار الميداني للحزمة P03 بتأكيد المالك في 22 ديسمبر 2026؛ يشمل ذلك P03.3 بنتيجة RECOVERY PASS المسجلة سابقًا، وإغلاق Security smoke لـP03.4 وفحص Theme/Keyboard/IME/Safe Area/Layout لـP03.5. تصنيف الإغلاق OWNER-CONFIRMED CLOSED؛ لا توجد في المستودع أدلة مرئية مستقلة أو مصفوفة OEM كاملة. على HEAD الحالي 2d622ccc05aea18e04185b9e8479244242d3fa05 نجحت التشغيلات: [Notes #51156322757](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51156322757)، [CodeMirror #51156322876](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51156322876)، و[Android APK #51156322786](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51156322786). يبقى TextField محرر الإنتاج الافتراضي، ولا يغلق هذا القرار بوابات P06/P15.
