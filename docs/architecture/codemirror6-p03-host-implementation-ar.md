# P03 — تنفيذ طبقة NoteEditorHost المحلية

**الحالة:** تنفيذ أولي لـ P03.1 وP03.3 وP03.4، مع إعادة استخدام Bundle المحلي الحالي.
**النطاق:** طبقة Host مستقلة؛ لا ربط بمسار NoteMarkdownEditorScreen ولا تغيير للمحرر الإنتاجي أو NotesRepository أو SQLite.
**بوابة الدخول:** اعتمدنا تأكيد المالك في 21 ديسمبر 2026 أن سيناريوهات P01.4 اكتملت بنجاح، بما فيها دورات الفتح والإغلاق ونجاح Snapshot النهائي.

## 1. الملفات الجديدة

- note_editor_host.dart: عقد مستقل للأوامر والأحداث وفتح/إغلاق المستند وSnapshot، ولا يكشف WebViewController.
- fake_note_editor_host.dart: تنفيذ ذاكرة حتمي لاختبارات Widget وحالات الجلسة.
- webview_note_editor_host.dart: مضيف محلي يعتمد loadFlutterAsset، ويؤخر فتح المستند حتى رسالة JavaScript ready، ثم ينتظر initialized قبل اعتبار المحرر جاهزاً.
- note_editor_host_security.dart: سياسة تنقل محلية، Allowlist لأنواع الرسائل، وحدود أحجام الرسائل والمستندات.
- note_editor_host_view.dart: محول واجهة لا يتعامل مع Platform Controller.
- note_editor_host_test.dart: اختبارات Fake Host وعقد الأمان وعرض Widget دون Platform View.

## 2. ضوابط دورة الحياة

- كل فتح مستند ينشئ Editor ID جديداً، وتظل callbacks الخاصة بعمر WebView مستقلة عن Generation المستند.
- الأحداث المتأخرة من Editor ID سابق لا تُطبق على الجلسة الحالية.
- الأوامر وSnapshot مرفوضة قبل جاهزية المحرر أو بعد إغلاق المستند.
- استبدال الجلسة ينهي طلبات Snapshot المعلقة بدلاً من تسليمها إلى جلسة جديدة.
- فشل تهيئة WebView أو تحميل مواردها يصدر حدث خطأ محدوداً؛ لا يوجد fallback تلقائي إلى إعداد أضعف.

## 3. حدود الأمان

- صفحة الاختبار محملة من Flutter Assets المحلية فقط.
- التنقل مسموح فقط إلى أصل https://flutter-asset أو file:// المحلي؛ الروابط الخارجية لا تفتح داخل WebView.
- Bridge يقبل protocolVersion 1 وأنواع رسائل معروفة فقط، مع حد 1 MiB للرسالة و2 MiB للمستند و256 تغييراً في الدفعة.
- لا توجد قناة Native عامة أو تمرير لمسارات ملفات أو SQL أو محتوى Markdown إلى Logs.
- JavaScript ما زال unrestricted داخل أصل محلي موثوق لأن CodeMirror يحتاج JavaScript. CSP وغياب الشبكة والتنقل الخارجي طبقات دفاع إضافية وليست بديلاً عن مراجعة كل موارد الحزمة.

## 4. ما لم يكتمل بعد

- P03.2: فصل اسم/مسار Spike إلى حزمة Assets إنتاجية، وتثبيت Manifest/Hash للتحقق من Bundle ضمن CI.
- P03.5: عقد Theme/Layout/keyboard resize وإعدادات اللغة والثيم.
- اختبارات تكامل على Android WebView الفعلي، وفشل renderer وإعادة تحميل الصفحة.
- تحديث واجهة Spike لتستخدم Host الجديد، ثم تقييم ربط الشاشة الإنتاجية في مرحلة لاحقة. لا يتم تفعيل CodeMirror للمستخدمين في هذا التقرير.

## 5. اختبارات القبول الأولية

الاختبارات الآلية تغطي Fake Host، جاهزية الأوامر، تغييرات المستند، Snapshot، حدود التنقل، Allowlist، وأحجام الرسائل. نجاحها لا يثبت وحده سلوك WebView على جهاز فعلي أو جاهزية P03 بالكامل.

**القرار:** P03 قيد التنفيذ. لا يُعلن اكتماله حتى إنهاء P03.2 وP03.5 واختبارات Android lifecycle/security المطلوبة.
