# P14.5 — Source Editing, Unified Diagnostics and Fallback

**الحالة:** تنفيذ وعقد واختبارات آلية مكتملة على فرع CodeMirror؛ القبول الميداني الشامل يبقى ضمن P15.  
**النطاق:** Mermaid editor preview داخل CodeMirror 6، وتوحيد تشخيصات فشل عارض Math وMermaid دون دمجها مع أخطاء Bridge.

## 1. حدود الملكية

- CodeMirror 6 هو مالك النص الحي وحالة التحديد/المؤشر وسجل التحرير.
- Lezer هو شجرة Markdown الوحيدة المستخدمة لاكتشاف كتل Mermaid؛ لا ينشأ AST موازٍ.
- Flutter/Dart تظلان مالكتي خدمات Observant والـHost والـBridge.
- SQLite و`content_md` يظلان مصدر التخزين الدائم دون Schema أو Storage Migration.
- TextField يظل مسار الرجوع الإنتاجي. هذه الوحدة لا تفعّل CodeMirror افتراضياً ولا تنفذ cutover.

## 2. عقد Source Editing وFallback

1. Mermaid Widget يعرض المصدر الخام أولاً أثناء التحميل.
2. النقر، أو Enter/Space عند تركيز Widget، يضع المؤشر في جسم الكتلة المصدرية داخل EditorView نفسها، دون كتابة أو إعادة صياغة أي حرف.
3. عند رفض الصيغة أو تجاوز حدود المصدر/التعقيد، أو فشل تحميل Runtime أو الرسم أو Cache أو Sanitizer، تبقى كتلة Markdown الأصلية مرئية وقابلة للتحديد والنسخ والتحرير.
4. لا يترك الفشل `aria-busy=true` عالقاً؛ التحول إلى fallback يضبطه على `false`.
5. رسالة الخطأ المعروضة ثابتة ومبنية على رمز مسموح، وليست `Error.message` أو stack trace.
6. تغيير هوية المستند/الجلسة/المراجعة أو إزالة Widget يجعل النتيجة المتأخرة غير صالحة؛ أما تعذر التحقق من الهوية أثناء الإتمام فينتهي إلى fallback آمن بدلاً من تعليق الحالة.

## 3. سجل التشخيصات الموحد

الوحدة `tool/codemirror6_spike/src/render_diagnostics.js` تجمع فشل Math وMermaid في ring buffer مشترك محدود إلى **40** سجلاً.

كل سجل له الحقول الخمسة فقط:

| الحقل | المعنى |
|---|---|
| `feature` | `math` أو `mermaid` |
| `stage` | `preflight`, `identity`, `render`, `sanitize`, `cache`, `output` |
| `code` | رمز خطأ من قائمة ثابتة خاصة بالعارض |
| `mode` | `inline`, `display`, أو `fenced_block` |
| `sourceLength` | طول المصدر بوحدات UTF-16، دون تخزين المصدر |

لا تُسجل محتويات الملاحظة أو المعادلة أو المخطط، ولا رسائل الاستثناء أو stack trace أو document/session IDs أو أي بيانات Bridge. رموز الخطأ غير المعروفة تتحول إلى `render_failed`. يعيد API نسخاً من السجلات حتى لا يستطيع المستهلك تعديل الحلقة الداخلية.

هذا السجل خاص بأخطاء Renderer؛ لا يُستخدم بدلاً من `NoteEditorBridgeErrorContract`، لأن فشل الرسم ليس فشل مزامنة أو بروتوكول.

## 4. مفتاح إيقاف Mermaid المستقل

- `OBSERVANT_ENABLE_MERMAID` متغير بناء يقبل `true` أو `false`؛ الافتراضي `true` للحفاظ على سلوك حزمة QA الحالية.
- عند ضبطه إلى `false` لا يثبت `mermaidRuntimeExtension` داخل Core Editor، وتظل كتل fenced code مصدراً عادياً في CodeMirror.
- لا يغير التعطيل مصدر المستند، ولا يحذف Mermaid fences، ولا يعطل Markdown أو Math أو Callout أو Tables أو محرر CodeMirror نفسه.
- `OBSERVANT_ENABLE_MERMAID_QA` مفتاح منفصل لحقن عطل Runtime في حزمة QA فقط؛ ليس Feature Flag للمستخدم ولا يُستخدم لتعطيل الميزة.

## 5. اختبارات القبول الآلية

- مطابقة Schema التشخيصات ورفض حقول المصدر/الاستثناءات.
- سعة سجل التشخيصات: 40 سجلاً مع filtering مستقل لكل عارض.
- تطبيع الرمز/المرحلة/الوضع والقيم الرقمية غير الصالحة.
- Mermaid syntax invalid: المصدر الخام يظل ظاهراً وتظل عملية Source Editing متاحة.
- Renderer exception: رمز تشخيص ورسالة آمنان، دون تسريب نص الاستثناء.
- فقدان identity provider أثناء الرسم: إنهاء حالة التحميل وإظهار المصدر الخام.
- Mermaid disabled: لا تثبيت extension مع بقاء CodeMirror وLezer ومصدر Markdown دون تغيير.
- بناء الأصول والتحقق من manifest في إعداد Mermaid الافتراضي وإعداد Mermaid المعطل.

## 6. حدود P15 المتبقية

نجاح الاختبارات الآلية والبناء لا يثبت سلوك OEM/WebView/IME الفعلي. يجب أن تتضمن P15.1–P15.3 فتح/تحرير/حفظ/إعادة فتح، فشل Runtime، تعطيل Mermaid، RTL/IME وإمكانية الوصول، وقياسات الجهاز الفعلي قبل أي gradual rollout. لا يتم تفعيل CodeMirror كمحرر الإنتاج الافتراضي في P14.5.
