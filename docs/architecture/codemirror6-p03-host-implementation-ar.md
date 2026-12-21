# P03 — تنفيذ طبقة NoteEditorHost وحزمة CodeMirror المحلية

**الحالة:** P03.1 مكتمل؛ تنفيذ P03.2 مضاف إلى الفرع ويخضع للتحقق الآلي في CI. لا يُعلن اكتمال P03 بالكامل قبل P03.5 واختبارات Android WebView الفعلية المطلوبة.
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

## 3. دورة الحياة والأمان

- كل فتح مستند ينشئ Editor ID جديداً، وتظل callbacks الخاصة بعمر WebView مستقلة عن Generation المستند.
- الأحداث المتأخرة من Editor ID سابق لا تُطبق على الجلسة الحالية.
- الأوامر وSnapshot مرفوضة قبل جاهزية المحرر أو بعد إغلاق المستند.
- استبدال الجلسة ينهي طلبات Snapshot المعلقة بدلاً من تسليمها إلى جلسة جديدة.
- التنقل من WebView محصور في أصل Flutter Asset المحلي؛ الروابط الخارجية لا تفتح داخل WebView.
- Bridge يقبل protocolVersion 1 وأنواع رسائل معروفة فقط، مع حد 1 MiB للرسالة و2 MiB للمستند و256 تغييراً في الدفعة.
- لا توجد قناة Native عامة أو تمرير لمسارات ملفات أو SQL أو محتوى Markdown إلى Logs.
- JavaScript unrestricted داخل أصل محلي موثوق لأن CodeMirror يحتاج JavaScript؛ CSP ومنع الشبكة والتنقل الخارجي طبقات دفاع إضافية، وليست بديلاً عن مراجعة الموارد.

## 4. ما لم يكتمل بعد

- P03.5: عقد Theme/Layout/keyboard resize وإعدادات اللغة والثيم.
- اختبارات تكامل على Android WebView الفعلي، وفشل renderer وإعادة تحميل الصفحة.
- لا يتم تفعيل CodeMirror للمستخدمين افتراضياً قبل اجتياز بوابات الحزمة واختبارات الأجهزة ومراجعة قرار المنتج.

## 5. اختبارات القبول

- بناء الحزمة من lockfile مقفل دون CDN أو طلب شبكة وقت التشغيل.
- رفض manifest بإصدار أو بروتوكول غير متوافق، أو مجموعة ملفات غير متوقعة، أو حجم/بصمة لا تطابق المحتوى.
- التحقق من مراجع HTML المحلية وCSP التي تمنع الاتصالات الخارجية.
- التحقق مجدداً داخل Flutter AssetBundle قبل تحميل WebView.
- تشغيل اختبارات Node التي تثبت نجاح سلامة Manifest واكتشاف التلاعب.
- تشغيل اختبارات Dart لعقد الأمان ومدقق الحزمة، إضافة إلى تحليل واختبارات Flutter الكاملة وبناء APK.

**القرار:** P03.2 يعالج تغليف الأصول وسلامتها وإصدارها، ولا يثبت وحده جاهزية WebView على جهاز فعلي أو اكتمال P03.
