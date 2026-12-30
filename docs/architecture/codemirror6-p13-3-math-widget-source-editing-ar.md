# P13.3 — Math Widget & Source Mode

**الحالة:** Implemented in the isolated CodeMirror runtime; production cutover remains deferred.  
**التاريخ:** 30 ديسمبر 2026  
**الاعتماد:** P13.1 Syntax Contract + P13.2 KaTeX candidate.

## النطاق والتنفيذ

- أضيفت MathPreviewWidget إلى مسار Decorations الخاص بـCodeMirror، ويُبنى الـWidget مباشرة داخل DOM الذي يديره EditorView.
- صيغتا $...$ وكتلة $$ تستخدمان Lezer nodes وحدود المصدر الأصلية. Inline ينتج Widget inline، وDisplay ينتج block replacement.
- يستخدم الـWidget KaTeX المثبت محلياً مع output: htmlAndMathml وtrust: false وthrowOnError: true وحدود maxExpand وmaxSize.
- لا يتم إنشاء EditorView أو TextField أو Controller إضافي للمعادلة. عند النقر أو الضغط Enter/Space على Widget، ينتقل المؤشر إلى بداية TeX داخل **نفس EditorView**؛ إزالة Replace decoration تكشف المصدر الكامل ومحدداته ليحرره المستخدم مباشرة.
- Widget قابل للتركيز، ومع حدث النسخ عليه يضع نص TeX الخام في text/plain بدلاً من نسخ HTML المعروض.
- التحديد داخل نطاق المعادلة يكشف Markdown الأصلي؛ لا يتم تعديل المصدر أو إعادة تسلسله عند العرض أو الدخول إلى وضع المصدر.
- الصيغ غير الصالحة أو التي تتجاوز 16,384 وحدة UTF-16 تعرض النطاق الأصلي كاملاً كنص خام غير HTML. لا تُعرض رسائل الاستثناء أو HTML من المصدر.
- لا ينشأ Widget جزئي عندما يتقاطع نطاق Math مع حافة visible range؛ يظل المصدر ظاهراً حتى يصبح النطاق كاملاً ضمن النطاق المرئي.
- CSS وWOFF2 الخاصة بـKaTeX تدمج في ملف CSS المحلي؛ CSP تسمح بـdata: في font-src فقط لخطوط WOFF2 المضمنة. لا توجد اتصالات أو تنزيلات Fonts وقت التشغيل ولا تتغير قائمة ملفات WebView المسموح بها.

## اختبارات القبول الآلية

- Inline وDisplay Widget وحدود replacement ومدى TeX.
- كشف المصدر عند دخول المؤشر إلى المعادلة.
- عدم رسم Widget جزئي عند قص viewport.
- تفعيل النقر ولوحة المفاتيح داخل Widget على نفس EditorView.
- نسخ TeX الخام لا HTML.
- TeX غير صالح يعود إلى المصدر الكامل كنص خامل.
- رفض روابط JavaScript غير الموثوقة في KaTeX.
- تكافؤ هوية Widget عند ثبات المصدر والموقع وتحديثها عند التغيير.

## حدود P13.3

- لم يتغير Bridge protocol أو Dart mirror أو Repository أو SQLite أو content_md.
- لم يتغير قارئ Flutter ولا flutter_math_fork.
- لم يتم تفعيل CodeMirror كمحرر افتراضي؛ يظل TextField مسار الإنتاج الافتراضي والـfallback.
- لم تُنفذ سياسة cache/async أو القياسات على جهاز فعلي؛ هذه بوابة P13.4.
- قبول TalkBack ونسخ/تحديد النص عبر long-press وIME على Android يحتاج تحققاً على الجهاز؛ اختبارات DOM لا تدعي إثبات سلوك OEM/WebView.

**الحكم:** P13.3 implementation + automated tests. لا يغلق P13.4/P13.5 أو اعتماد Renderer الإنتاجي.
