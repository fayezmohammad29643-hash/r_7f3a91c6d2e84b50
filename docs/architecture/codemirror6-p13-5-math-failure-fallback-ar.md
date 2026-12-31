# P13.5 — Math Failure Fallback

**الحالة:** Implemented in the isolated CodeMirror runtime; production cutover remains deferred.
**التاريخ:** 30 ديسمبر 2026
**الاعتماد:** P13.1 syntax contract، P13.2 KaTeX 0.19.4، P13.3 source-preserving widget، P13.4 async/cache lifecycle.

## سياسة الفشل

- يبدأ Widget بعرض Markdown المصدر الكامل كنص DOM غير مفسر. لا يُستبدل إلا بعد نجاح KaTeX والتحقق من هوية المستند والجلسة والـrevision.
- TeX غير المدعوم/غير الصالح، المصدر الأكبر من الحد، ناتج HTML الأكبر من الحد، فشل المحرك، وفشل طلب Cache كلها تعود إلى المصدر الخام نفسه.
- لا تدخل تفاصيل الاستثناءات أو المصدر إلى سجل التشخيص. التشخيص محدود إلى 40 حدثاً، ويحتوي رمزاً ثابتاً ونمط المعادلة وطول المصدر فقط.
- يضاف إلى DOM مؤشر fallback ثابت ورمز خطأ محدود، مع وصف وصول يوضح أن المعاينة غير متاحة وأن المصدر الأصلي ظاهر. لا يستخدم HTML في مسار fallback؛ بل textContent.
- لا يستطيع فشل DOM update أو إلغاء Widget أثناء dispose أن يتسرب كاستثناء إلى دورة حياة CodeMirror.
- تظل حراسة document object/revision/session سارية؛ النتائج القديمة لا تغير DOM الحالي.
- هوية الرسم Fail-Closed: غياب `getCurrentIdentity` أو `documentId` أو `sessionId` الصالح يمنع طلب Cache/Renderer ويُبقي المصدر الخام مع `identity_unavailable`؛ كما يُرفض اكتمال الطلب إذا اختفت الهوية قبل تطبيق النتيجة.

## مفتاح Math المستقل

- متغير البناء OBSERVANT_ENABLE_MATH يقبل true أو false فقط، والافتراضي true.
- false يعطل إنشاء Math widgets وإرسال أي طلبات render/cache. يظل Lezer syntax/source كما هو، ولا تتغير أي محارف أو delimiters أو ranges في المستند.
- المفتاح مستقل عن OBSERVANT_ENABLE_CALLOUTS ولا يغير تفعيل CodeMirror أو الجداول أو بقية Markdown preview.
- لا يغير هذا المفتاح إعداد الإنتاج أو مسار TextField؛ إنه مفتاح build/runtime للـCodeMirror Spike المعزول.

## التغطية الآلية

- Math disabled: Inline وDisplay source يبقيان مطابقين حرفياً، دون cache entries أو pending work.
- renderer exception: raw source remains visible، ولا تُعرض تفاصيل الاستثناء.
- output limit: أي HTML يتجاوز الحد يُرفض بالكامل ويعود المصدر، دون عرض HTML جزئي.
- cache request exception: fallback آمن ومتزامن.
- diagnostic ring buffer: أقصى 40 سجلاً، ولا يحتفظ بـTeX أو exception text.
- إضافة CI build منفصل مع OBSERVANT_ENABLE_MATH=false ثم إعادة بناء الحزمة الافتراضية والتحقق من سلامة الأصول.

## حدود القبول

لا تغيير في Bridge أو Flutter Reader أو flutter_math_fork أو NotesRepository أو SQLite أو content_md أو production routing. لا CDN أو Worker أو صلاحيات CSP جديدة. قياس WebView الفعلي واختبار الذاكرة/الاستجابة على الجهاز يظلان جزءاً من بوابة أداء الجهاز، ولا تستبدلهما اختبارات Node/CI.
