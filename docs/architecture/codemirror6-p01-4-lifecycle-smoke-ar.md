# P01.4 — اختبار دورة حياة CodeMirror WebView

**تاريخ التنفيذ البرمجي:** 20 ديسمبر 2026  
**الحالة:** `IMPLEMENTED — CI VERIFIED / OWNER-REPORTED PHYSICAL DEVICE PASS (QUALITATIVE)`  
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

**إفادة المالك:** بتاريخ 20 ديسمبر 2026 أفاد المالك بأنه نفّذ سيناريوهات P01.4 الموضحة في القسم 4، وأنها نجحت دون مشكلة ملحوظة. نسجل النتيجة كـ **PASS وفق إفادة المالك** على الجهاز المسجل، ولا نصفها بأنها تحقق مستقل أو سجل Telemetry قابل لإعادة المراجعة؛ لم تُرفق لقطة شاشة للعدادات أو قيم القياس.

| السيناريو | النتيجة | الأدلة/القيم |
|---|---|---|
| خمس دورات فتح/إغلاق الشاشة | PASS — إفادة المالك | اكتملت الدورات الخمس حسب الإفادة؛ أزمنة الدورات غير مسجلة |
| ثلاث دورات Background/Foreground | PASS — إفادة المالك | اكتملت 3 دورات حسب الإفادة؛ قيم Background/Resume وResume checks غير مرفقة |
| خمس عمليات WebView recreation | PASS — إفادة المالك | اكتملت 5 عمليات حسب الإفادة؛ قيمة Recreated النهائية غير مرفقة |
| بقاء المستند والـrevision بعد إعادة الإنشاء | PASS — إفادة المالك | لم يُبلّغ عن فقد النص؛ قيم revision قبل/بعد غير مرفقة |
| تدوير الجهاز/تغيير قياس النافذة | PASS — إفادة المالك | لم يُبلّغ عن قص أو تعطل؛ Resize count وViewport النهائي غير مرفقين |
| زمن جاهزية الصفحة والمحرر | لم تُسجل القيم | Page ready: غير متاح؛ Editor ready: غير متاح |
| ذاكرة البداية | لم تُسجل القيم | Host process RSS: غير متاح؛ JS heap: غير متاح أو لم يُذكر إن كان N/A |
| الكتابة السريعة وSnapshot قبل الإغلاق | نجاح وفق إفادة المالك | لم يذكر المالك هل كانت النتيجة التفصيلية PASS أم RECOVERED؛ لم يُرفق final sequence |
| رسائل الجلسات القديمة والتوقف الأمامي المشتبه | لم تُسجل العدادات | Stale messages dropped وMaximum heartbeat gap وSuspected stalls غير متاحة؛ لا نستنتج أنها صفر |

**قراءة النتيجة:** نجاح السيناريو الوظيفي مسجل وفق إفادة المالك، لكن عدم توفر لقطة القياسات يعني أننا لا نستطيع تأكيد أرقام العدادات أو إثبات أن Stale messages dropped أو Suspected stalls تساوي صفراً. لا يوجد عيب Lifecycle قابل لإعادة الإنتاج أبلغ عنه المالك.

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

نتائج CI تثبت بناء الاختبار ونجاح التحليل والاختبارات الآلية. أما نتائج الهاتف فهي PASS وفق إفادة المالك، وليست تحققاً مستقلاً. لا تتوفر قياسات Page/Editor ready أو RSS/JS heap أو heartbeat أو stale-message counters، لذلك تبقى هذه القيم غير موثقة ولا يجوز استنتاجها من نجاح السيناريو الوظيفي.

## 7. قرار P01.4

**القرار البرمجي:** أداة lifecycle smoke منفذة ومعزولة، وتتضمن session fencing وSnapshot recovery ومقاييس startup/memory/heartbeat.  
**قرار القبول الميداني:** `PASS — OWNER-REPORTED / QUALITATIVE`; القيم الرقمية واللقطات غير مرفقة.  
**البوابة التالية:** اكتمل تجميع الأدلة في P01.5، وصدر القرار `GO WITH RESTRICTIONS` للانتقال إلى P02 فقط.
