# P01.4 — اختبار دورة حياة CodeMirror WebView

**تاريخ التنفيذ البرمجي:** 20 ديسمبر 2026  
**الحالة:** `IMPLEMENTED — CI VERIFIED / OWNER-CONFIRMED FIELD PASS (21 DECEMBER 2026)`  
**النطاق:** شاشة Spike فقط؛ لا تغيير في محرر الإنتاج أو NotesRepository أو SQLite.  
**الجهاز المخصص للتحقق الميداني:** realme C11 2021 / RMX3231 / Android 11.

## 1. هدف الاختبار

التحقق من أن إنشاء وإتلاف WebView، والانتقال إلى الخلفية والعودة، وتغير قياسات النافذة، لا يترك جلسة JavaScript قديمة تؤثر في المحرر الجديد ولا يفقد النص قبل أخذ Snapshot نهائي عند إغلاق شاشة الاختبار.

لا يثبت هذا الاختبار ديمومة النص؛ شاشة Spike غير متصلة بـNotesRepository ولا تكتب إلى `note_pages.content_md`.

## 2. تنفيذ أداة القياس

تم توسيع `lib/features/notes/dev/codemirror6_webview_spike.dart` وإضافة `codemirror6_lifecycle_diagnostics.dart`:

| القياس/السلوك | التنفيذ |
|---|---|
| فتح جلسة WebView | يبدأ عداد session generation وStopwatch قبل إعداد Controller |
| إغلاق وإعادة إنشاء WebView | زر Recreate يطلب Snapshot من الجلسة الحالية، ثم يبدل `WebViewWidget` بمفتاح جديد وController جديد |
| عزل الجلسات | كل JavaScript callback يحتفظ برقم جيل إنشائه؛ الرسائل من أي جيل غير حالي تُهمل وتُعد |
| حفظ حالة الاختبار خلال إعادة الإنشاء | تمرير مستند Snapshot وآخر revision إلى الجلسة الجديدة |
| الخلفية/العودة | `WidgetsBindingObserver` يسجل hidden/paused/resumed؛ بعد العودة يطلب Snapshot خلال مهلة خمس ثوانٍ |
| التدوير/تغيير قياس النافذة | رصد logical width/height وdevice-pixel-ratio عند تغير Flutter window metrics |
| جاهزية الصفحة | الزمن من بدء إعداد WebView حتى رسالة JavaScript `ready` |
| جاهزية CodeMirror | الزمن من بدء إعداد الجلسة حتى رسالة `initialized` |
| ذاكرة البداية | Flutter host process RSS بعد تهيئة المحرر، وJS heap used/total إن أتاح Chromium `performance.memory` |
| التوقف/التجمد المحتمل | JavaScript heartbeat كل ثانية؛ تُسجل أكبر فجوة ويُبلغ عن فجوة أمامية تتجاوز أربع ثوانٍ |
| الكتابة السريعة ثم الإغلاق | اعتراض زر الإغلاق/Android Back وطلب Snapshot أخير؛ التقرير يميز بين PASS للمزامنة القائمة وRECOVERED لتغييرات Bridge المتأخرة وFAILED للمهلة/البيانات غير الصالحة |

## 3. تفسير قياس الذاكرة

- `ProcessInfo.currentRss` هو RSS للعملية المضيفة التي تشغل Flutter/Dart، وليس قياس PSS لعملية WebView renderer المنفصلة. معنى RSS يتأثر بالمنصة وقد يحتسب صفحات ذاكرة مشتركة.
- `performance.memory` واجهة Chromium غير قياسية وقد لا تتوفر في كل إصدار Android System WebView؛ عند غيابها تعرض الشاشة `N/A`.
- لا يجوز جمع القياسين أو تقديم أي منهما على أنه قياس كامل لذاكرة التطبيق + renderer.
- القياس الحالي عينة ابتدائية لكل جلسة، وليس منحنى تسرب ذاكرة أو بديلاً عن Android Studio Memory Profiler/Perfetto.

## 4. سيناريو التحقق الميداني

استخدم APK الاختبار المبني مع `OBSERVANT_ENABLE_CODEMIRROR_P01=true`:

1. افتح Observant ثم Notes واضغط أيقونة الاختبار (القارورة العلمية). سجل Page ready وEditor ready وHost RSS وJS heap.
2. اكتب نصاً عربياً وإنجليزياً ومختلطاً مع أسطر متعددة.
3. نفذ خمس مرات فتح شاشة الاختبار ثم إغلاقها من خلال زر الإغلاق/Android Back. يجب أن يظهر تقرير Snapshot النهائي قبل مغادرة الشاشة.
4. أعد فتحها، ثم أرسل التطبيق إلى الخلفية بزر Home أو مبدل التطبيقات، وعد إلى Observant ثلاث مرات. تحقق من زيادة Background/Resume ومن نجاح Resume snapshot check بعد كل عودة.
5. أعد فتح شاشة الاختبار، واستخدم Recreate WebView خمس مرات. يجب أن يزيد Session/Recreated، وأن يبقى النص والـrevision محفوظين، وألا تُطبق أي رسالة من جيل سابق على الجلسة الجديدة. سجل Stale messages dropped؛ القيمة صفر مقبولة، أما أي قيمة موجبة فتحتاج مراجعة سجل الرسائل والتأكد من أنها رُفضت فعلاً.
6. فعّل Auto-rotate ودوّر الجهاز، أو استخدم تقسيم الشاشة/تغيير قياس النافذة عند توفره. تحقق من تغير Viewport/Resize وعدم قص المحرر أو فقد التركيز بصورة دائمة.
7. اكتب بسرعة فقرة عربية وأخرى إنجليزية ونصاً مختلطاً مع عدة أسطر. أغلق عبر Android Back أو زر الإغلاق. يجب أن يستجيب Snapshot النهائي خلال خمس ثوانٍ.
8. سجل نتيجة الإغلاق:
   - `PASS`: كان Dart mirror متطابقاً بالفعل مع مستند CodeMirror.
   - `RECOVERED`: أعاد Snapshot النهائي تغييرات أحدث من Bridge قبل إغلاق WebView؛ هذا يكشف تأخر Bridge وتمت استعادة النص داخل جلسة الاختبار.
   - `FAILED`: لم يصل Snapshot صحيح خلال خمس ثوانٍ أو تراجع revision/لم يكن المستند صالحاً.
9. راقب Suspected stalls. العداد مؤشر heartbeat smoke فقط؛ لا يعتبر دليلاً وحيداً على ANR أو تجمد Android.

**تنبيه:** بعد إغلاق الشاشة ثم فتحها من جديد يبدأ مستند Spike التجريبي من نص البداية. لا تختبر هنا استعادة بعد قتل التطبيق أو التخزين الدائم؛ ذلك خارج P01.4 ويتطلب مسار Persistence لاحقاً.

## 5. حدود الاختبار

- إتمام CI يثبت بناء الحزمة واختبارات وحدات عدادات Lifecycle، لكنه لا يثبت تفاعل Android WebView على جهاز فعلي.
- تدوير الجهاز يختبر تغير Flutter window metrics؛ لا يضمن وحده اختبار جميع أوضاع multi-window.
- إشارة heartbeat قد تتأثر بجدولة Android أو ضغط الجهاز؛ تسجل كـsuspected stall ولا تُصنف تلقائياً كعيب قطعي.
- اختبار Snapshot عند الإغلاق يثبت إمكان استخراج أحدث نص قبل الإتلاف، لكنه لا يثبت حفظه بعد مغادرة الشاشة.

## 6. سجل النتائج الميدانية

**إفادة المالك:** بتاريخ 20 ديسمبر 2026 قال المالك إنه يعتقد أن اختبارات P01.4 التي نفذها نجحت. نعامل ذلك بوصفه **اجتيازاً ميدانياً مبدئياً وفق تقدير المالك**، وليس تأكيداً قطعياً لكل عداد أو تحققاً مستقلاً. لا توجد لقطة شاشة للعدادات أو قيم القياس مرفقة.

| السيناريو المستهدف في البروتوكول | الحالة المسجلة | الأدلة/القيم |
|---|---|---|
| خمس دورات فتح/إغلاق الشاشة | اجتياز مبدئي وفق تقدير المالك | لم تُرفق قراءة تثبت العدد النهائي للدورات |
| ثلاث دورات Background/Foreground | اجتياز مبدئي وفق تقدير المالك | قيم Background/Resume وResume checks غير مرفقة |
| خمس عمليات WebView recreation | اجتياز مبدئي وفق تقدير المالك | قيمة Recreated النهائية غير مرفقة |
| بقاء المستند والـrevision بعد إعادة الإنشاء | لا يوجد فقد مُبلغ عنه | قيم revision قبل/بعد غير مرفقة؛ لا يوجد سجل مستقل |
| تدوير الجهاز/تغيير قياس النافذة | لا توجد مشكلة مُبلغ عنها | Resize count وViewport النهائي غير مرفقين |
| زمن جاهزية الصفحة والمحرر | لم تُسجل القيم | Page ready وEditor ready غير متاحين |
| ذاكرة البداية | لم تُسجل القيم | Host process RSS وJS heap غير متاحين |
| الكتابة السريعة وSnapshot قبل الإغلاق | اجتياز مبدئي وفق تقدير المالك | لا نعرف هل النتيجة التفصيلية PASS أم RECOVERED؛ final sequence غير مرفق |
| رسائل الجلسات القديمة والتوقف الأمامي المشتبه | لم تُسجل العدادات | Stale messages dropped وMaximum heartbeat gap وSuspected stalls غير متاحة؛ لا نستنتج أنها صفر |

**قراءة النتيجة:** تقدير المالك إيجابي ولا توجد مشكلة Lifecycle قابلة لإعادة الإنتاج أبلغ عنها. لكن عدد الدورات والنتائج التفصيلية غير مثبتة بلقطات العدادات، لذلك تبقى P01.4 **PROVISIONAL PASS** إلى أن تتوفر قراءة تؤكد إكمال 5/3/5 ونوع نتيجة Snapshot النهائي. لا نفترض أن أي عداد يساوي صفراً.

## 7. تحقق CI للشفرة وأدوات الاختبار

تم التحقق من الشفرة على commit
`28356392027ebc22f2a7f4c58f0b1e0df11cf02d`، على الفرع نفسه وPR #13.

| التحقق | النتيجة |
|---|---|
| CodeMirror JavaScript bundle | Success |
| اختبارات اتجاه RTL/LTR JavaScript | 5/5 passed |
| Dart Bridge + Lifecycle unit tests | 13/13 passed |
| Flutter static analysis للمصادر التجريبية | No issues found |
| Full Flutter static analysis | No issues found |
| Full Flutter test suite | 514/514 passed |
| Android 32-bit Release APK | Success; artifact uploaded |

**GitHub Actions:**
- CodeMirror validation: `50670286016` — Success.
- Notes consolidated validation: `50670285974` — Success.
- Android APK build: `50670286001` — Success.

نتائج CI تثبت بناء الاختبار ونجاح التحليل والاختبارات الآلية. أما نتائج الهاتف فهي اجتياز مبدئي وفق تقدير المالك، وليست تحققاً مستقلاً أو تأكيداً كمياً. لا تتوفر قيم Page/Editor ready أو RSS/JS heap أو heartbeat أو stale-message counters، لذلك تبقى هذه القيم غير موثقة ولا يجوز استنتاجها.

## 7. قرار P01.4

**القرار البرمجي:** أداة lifecycle smoke منفذة ومعزولة، وتتضمن session fencing وSnapshot recovery ومقاييس startup/memory/heartbeat.  
**قرار القبول الميداني:** `PROVISIONAL PASS — OWNER ASSESSMENT`; يلزم تأكيد أعداد الدورات ونوع نتيجة Snapshot قبل بدء P03.  
**البوابة التالية:** يسمح قرار P01.5 ببدء P02 فقط مع بقاء هذا القيد موثقاً.

## 8. ملحق تأكيد المالك — 21 ديسمبر 2026

أرسل المالك قراءة شاشة P01.4، وأكد أن اختبار الفتح/الإغلاق وSnapshot النهائي نجحا. القيم أدناه من لقطة الشاشة كما ظهرت:

| القياس | القيمة المبلّغ عنها |
|---|---:|
| WebView recreation | 5 |
| Background / Resume | 9 / 9 |
| Resume checks | 9؛ failed 0؛ recovered 0 |
| Resize events | 0 |
| Maximum heartbeat gap | 1,392 ms |
| Suspected stalls | 0 |
| Stale messages dropped | 22 |
| Page ready | 347 ms |
| Editor ready | 416 ms |
| First editor ready | 389 ms |
| Host process RSS | 109.5 MiB |
| WebView JS heap | 9.5 / 9.5 MiB |
| Viewport | 320 × 667 @ 2.25 |

كما أكد المالك إكمال خمس دورات فتح/إغلاق وثلاث دورات انتقال للخلفية والعودة، وأن Snapshot النهائي نجح. لم يتذكر المالك هل صنّف مربع النتيجة النهائي الحالة PASS أم RECOVERED؛ لذلك نسجل نجاح Snapshot وفق إفادته ولا نخترع التصنيف. قيمة recovered 0 في Resume checks ليست تصنيف Final Snapshot.

**قرار P01.4:** OWNER-CONFIRMED FIELD PASS — ACCEPTED FOR P03 ENTRY. هذا تأكيد مالك وليس تسجيل شاشة أو تحققاً مستقلاً. وتظل قيود الجهاز والمنصة المذكورة في التقرير قائمة.