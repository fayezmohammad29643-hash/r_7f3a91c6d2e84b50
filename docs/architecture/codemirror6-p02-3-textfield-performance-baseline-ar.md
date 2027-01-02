# P02.3 — خط أساس أداء محرر TextField الحالي

**التاريخ:** 21 ديسمبر 2026  
**الفرع:** research/codemirror6-integration-architecture-20261219  
**PR:** #13 — Draft / Open / غير مدموج  
**الحالة:** **BASELINE CAPTURED — 3/3 PROFILE RUNS ACCEPTED (RMX3231 / ANDROID 11)**

## القرار التنفيذي

تم تجهيز أداة Profile-mode قابلة للتكرار، ونُفذت ثلاث تشغيلات فعلية على جهاز RMX3231 المرجعي. تُعتمد النتائج الواردة أدناه خط أساس TextField لهذا الجهاز وحده. لا تُستخدم أرقام CI Runner كأداء هاتف.

## Fixtures المشتركة

| المعرّف | المحتوى |
|---|---|
| small | ملاحظة قصيرة، عربي/إنجليزي، قوائم، رابط وكتلة كود |
| medium | 32 قسماً بفقرات مختلطة وقوائم |
| large | 180 قسماً لملاحظة طويلة |
| dense | جداول، روابط، كتل كود، قوائم، Callout، Math وMermaid |

كل Fixture حتمي وله معرف ثابت، SHA-256، UTF-8 bytes، UTF-16 code units وعدد الأسطر. لا يُطبع نص الملاحظة في نتائج القياس. تبقى IDs والمحتويات ثابتة لمقارنة CodeMirror الأولى؛ أي تغيير لاحق يتطلب إصدار Fixture جديداً موثقاً.

## طريقة القياس

يعمل الاختبار على Android فعلي في Flutter Profile mode، ويفتح شاشة الملاحظة الحالية مباشرةً. شرط الجاهزية هو ظهور TextField ذي المفتاح note-markdown-content-field ووجود EditableText مع نص المصدر المطابق، ثم انتظار FrameTiming لإطار العرض.

لكل Fixture: أول فتح لمسار المحرر بعد تهيئة التطبيق وقاعدة البيانات، ثم 3 warm-ups، ثم 20 فتحاً warm مقاساً. بعد آخر فتح، يسجل 20 تغييراً حتمياً للمتحكم عند بداية المستند ووسطه ونهايته (60 عينة لكل Fixture)، ويعيد النص الأصلي بعد كل عينة. تستخدم offsets بوحدات UTF-16 وتُحمى أزواج surrogate من الانقسام.

تُسجل p50/p95 nearest-rank لزمن الفتح، ووقت استجابة تعديل المتحكم حتى الإطار التالي، وFrameTiming build/raster، وRSS للعملية قبل الفتح وبعد الجاهزية. الفتح الأول للمحرر يبقى قراءة منفصلة ولا يحسب percentile. لا تُدمج نتائج أجهزة أو أوضاع Build مختلفة.

## فصل UI عن التخزين

يفتح الاختبار قاعدة SQLite مؤقتة حقيقية، ويشغّل NotesSchema وتهيئة NotesRepository وقراءة الصفحة عبر getPageById. أثناء عينات الكتابة، يعترض Repository الاختباري saveMarkdownContent ويعيد نسخة محدثة في الذاكرة؛ لا تُقاس كتابة SQLite ضمن Edit-to-frame. بذلك يشمل Ready latency التهيئة والقراءة الفعلية، بينما يظل زمن الكتابة الدائمة ممثلاً بالاختبار الموجود test/performance/notes_performance_benchmark_test.dart. لا تُكرر P02.3 سيناريو الـ64 صفحة/6,144 فقرة.

## حدود تفسير النتائج

| القياس | ما يثبته | ما لا يثبته |
|---|---|---|
| Ready latency | زمن تركيب شاشة TextField حتى الجاهزية المقاسة | لا يشمل انتقال صفحة المكتبة أو فتح IME الفعلي |
| Controller-to-frame | استجابة المستند بعد تغيير TextEditingController وحتى الإطار التالي | ليس physical keypress أو Gboard/Microsoft Keyboard latency |
| FrameTiming | Build وRaster للإطار المرتبط بالعينة | ليس FPS طويل المدى أو تجربة التمرير الكاملة |
| Process RSS | ذاكرة عملية التطبيق | ليس Android PSS أو WebView renderer/JS heap |

لا يجري عد Widgets أو Render Objects؛ لم تتوفر أداة موثوقة منخفضة الكلفة على جهاز Profile. يجب أن يظل اختبار الكتابة العربية الفعلية وIME/Composition/Autocorrect يدوياً ومنفصلاً، ولا تستبدله تغييرات المتحكم الآلية.

## الجهاز وبيئة التشغيل

الجهاز المسجل في P01 هو realme C11 2021 / RMX3231 / Android 11، ولوحة المفاتيح المسجلة Microsoft Keyboard. يتحقق المشغل افتراضياً من طراز RMX3231 وAndroid 11 ويتوقف عند الاختلاف إلا إذا غُيّر المرجع صراحةً. يسجل كذلك الشركة والطراز وAndroid API وBuild fingerprint وIME وإصدارها إن أمكن وfont scale وحجم/كثافة الشاشة وحالة الطاقة والبطارية والحرارة وFlutter/Dart.

ينشئ المشغل Android scaffold داخل Git worktree مؤقت عند SHA الجاري؛ يطابق minSdk 21 وcompileSdk 36 وtargetSdk 34 وإصدارات Android Gradle Plugin/Kotlin/Gradle المستخدمة في CI. تزال مساحة العمل المؤقتة ولا تعدل checkout المطور.

## التشغيل من الهاتف مباشرةً دون كمبيوتر

أضيفت نقطة تشغيل مستقلة `tool/notes_editor_benchmark/mobile_main.dart`، ويُبنى لها APK بوضع Flutter Profile داخل GitHub Actions كـArtifact باسم `Observant-TextField-Baseline-Profile`. لا يحتاج هذا المسار إلى كمبيوتر أو USB debugging أو ADB أو Flutter SDK محلياً.

1. افتح PR #13 من متصفح الهاتف أو تطبيق GitHub، ثم افتح آخر تشغيل **Build Observant APK** ونزّل Artifact `Observant-TextField-Baseline-Profile` (ZIP؛ مدة الاحتفاظ سبعة أيام). فك الضغط وثبّت ملف APK على الهاتف.
2. اسم التطبيق **Observant P02.3 Baseline** ومعرّفه `com.example.observant.baseline`؛ فهو تطبيق منفصل لا يستبدل Observant ولا يفتح قاعدة ملاحظات الإنتاج. ينشئ قاعدة SQLite مؤقتة خاصة به ويستخدم بيانات Fixtures الثابتة فقط.
3. تحقّق من الحقول المسبقة قبل التشغيل: RMX3231 وAndroid 11 ولوحة المفاتيح النشطة. قيم الطراز والإصدار ولوحة المفاتيح مُسبقة من سجل P01 لكنها ليست قراءة تلقائية لخصائص Android؛ لوحة المفاتيح المرجعية المسجلة هي Microsoft Keyboard.
4. شغّل القياس والهاتف في المقدمة دون الانتقال لتطبيق آخر. بعد التشغيل الأول اختر إغلاق التطبيق ثم افتحه من أيقونته وابدأ الثاني، ثم كرر للثالث. لا تمسح بيانات تطبيق القياس ولا تحذفه بين التشغيلات.
5. بعد التشغيل الثالث استخدم زر مشاركة JSONL وأرسل الملف إلى هذه المحادثة. يحتفظ التطبيق بسجلات التشغيلات الثلاث في مساحة التطبيق الخاصة حتى المشاركة.

يستخدم هذا المسار Profile على الجهاز نفسه، وأربع Fixtures، وثلاث مرات Warm-up، و20 عملية فتح مقاسة، و60 تغييراً آلياً للمتحكم لكل Fixture. يسجل `FrameTiming` وRSS لعملية التطبيق. بيانات الطراز وAndroid وIME يراجعها المستخدم يدوياً وليست اكتشافاً آلياً. ولا يسجل هذا المسار font scale أو حرارة/بطارية الجهاز أو IME version تلقائياً؛ يبقى مسار ADB للمطورين متاحاً لجمع هذه التشخيصات الإضافية.

**حدود القياس:** تغييرات `TextEditingController` لا تقيس ضغطات لوحة المفاتيح أو زمن IME الفعلي، و`ProcessInfo.currentRss` ليس Android PSS. يبقى فحص الكتابة العربية اليدوية وComposition/Autocorrect منفصلاً. يظل APK أداة قياس فقط ولا يستخدم كنسخة إنتاجية.

## التشغيل من الكمبيوتر (مسار المطور)

على checkout نظيف، بعد تفعيل USB debugging والتحقق من الهاتف عبر adb devices -l:

~~~bash
DEVICE_ID='<adb-device-id>' tool/notes_editor_benchmark/run_android_baseline.sh
~~~

يُنفذ التشغيل 3 مرات منفصلة على الجهاز نفسه. تُحفظ الملفات الناتجة تحت /tmp/observant-textfield-baseline/<UTC-run-id>/، ومنها baseline.jsonl وdevice-profile.txt وflutter-drive.log، وandroid-process-meminfo.txt إذا بقي التطبيق حياً. لا تجمع قياسات مختلفة الأجهزة/النسخ/الأوضاع.

## قفل الاعتماديات وفحوص CI

أضيفت `integration_test` كاعتماد SDK ضمن dev_dependencies. فشل التحقق الأول بـ`flutter pub get --enforce-lockfile` لأن القفل اليدوي الأول لم يتضمن إغلاق SDK/transitive الكامل؛ شخّص السجل أربع حزم مفقودة (`flutter_driver`, `fuchsia_remote_debug_protocol`, `sync_http`, `webdriver`). لم يتم إضعاف شرط CI.

أُعيد توليد `pubspec.lock` في GitHub Actions باستخدام Flutter 3.47.5 / Dart 3.13.4. انتهى تشغيل bootstrap `50740360027` بنجاح، وسجل `Changed 4 dependencies!` ثم أودع القفل المولّد على الفرع. يتضمن القفل الحالي `integration_test`, `flutter_driver`, `fuchsia_remote_debug_protocol`, `sync_http 0.3.2`, و`webdriver 3.2.0` مع SHA-256 لحزم pub المستضافة. أزيل workflow المؤقت ذو صلاحية الكتابة بعد توليد القفل.

يعيد CI الأساسي الآن تنفيذ `flutter pub get --enforce-lockfile`، وتحليل التطبيق الكامل، والاختبارات الكاملة. لا تُعتبر نجاحات bootstrap دليلاً على اجتياز تلك البوابات.
## مخرجات P02.3 وقرار الإغلاق

- test/performance/notes_editor_baseline_fixtures.dart: Fixtures موحدة.
- test/performance/notes_editor_baseline_metrics.dart واختباراتها: percentile helpers وفحص UTF-16.
- integration_test/notes_textfield_baseline_test.dart وtest_driver/integration_test.dart: قياس Profile الفعلي.
- tool/notes_editor_benchmark/: المشغل وتعليماته.

نجح CI في بناء APK Profile ورفع Artifact مستقل، لكن ذلك يثبت قابلية البناء والرفع فقط ولا يثبت التشغيل على هاتف فعلي.

**تحديث الحالة:** الفقرة السابقة عن انتظار نتائج الجهاز أصبحت تاريخية بعد استلام التشغيلات الثلاث. الحالة الحالية موثقة في قسم النتائج الميدانية أدناه: `BASELINE CAPTURED — 3/3 RUNS ACCEPTED`. نجاح بناء APK لا يُستخدم بديلاً عن تلك القياسات الفعلية.


## النتائج الميدانية — ثلاثة تشغيلات Profile على الجهاز المرجعي (21 ديسمبر 2026)

**الحالة:** `BASELINE CAPTURED — 3/3 RUNS ACCEPTED`

استُلمت ثلاثة سجلات JSONL من التطبيق المستقل على الجهاز نفسه وبنفس commit `f7635f9ba0963b10749d960f9d76a63411dbb2b5`:

- الجهاز: realme C11 2021 / RMX3231، Android 11، runtime `RMX3231_11.A.125`.
- لوحة المفاتيح المسجلة: Microsoft Keyboard (حقل راجعه المستخدم؛ ليس اكتشافاً آلياً).
- Flutter Profile، Dart 3.13.4، ARM 32-bit.
- الشاشة: 720×1501 px، DPR 2.25، مساحة منطقية 320×667.11.
- التشغيلات: 07:54:43Z و08:00:17Z و08:05:00Z في 2026-12-21.
- SHA-256 لكل Fixture متطابق بين التشغيلات الثلاث؛ لذلك لم تتغير بيانات المقارنة.
- لكل تشغيل: 4 Fixtures × 3 warm-ups × 20 warm opens، و20 controller edits لكل موضع (start/middle/end). المحصلة: 240 warm opens و720 edit probes عبر التشغيلات الثلاث.

### ملخص الأرقام

الأرقام أدناه هي **وسيط القيم الإحصائية الثلاث المسجلة على مستوى كل تشغيل**؛ أي وسيط p50 لكل تشغيل ووسيط p95 لكل تشغيل، وليست إعادة حساب percentile من العينات الخام المجمعة. الأوقات بالميلي ثانية. RSS delta هو وسيط p50 الموقّع من التشغيلات الثلاث، محولاً إلى MiB.

| Fixture | UTF-8 bytes | Warm open p50 | Warm open p95 | First open (median) | Mid-edit → frame p50 | Mid-edit → frame p95 | Mid-frame build p50 | Mid-frame raster p50 | RSS delta p50 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| small | 380 | 243.380 | 298.407 | 332.119 | 134.735 | 148.942 | 23.475 | 7.818 | +0.87 MiB |
| medium | 12,425 | 246.378 | 347.150 | 665.508 | 325.421 | 337.898 | 189.484 | 15.778 | +1.67 MiB |
| large | 93,239 | 497.022 | 583.143 | 4,149.915 | 1,186.930 | 1,329.519 | 311.841 | 49.719 | +3.44 MiB |
| dense | 39,836 | 316.700 | 431.650 | 5,054.215 | 514.157 | 609.244 | 149.512 | 26.082 | +2.93 MiB |

### الاستنتاجات

1. **large / middle هو عنق الزجاجة الأساسي.** زمن controller-to-next-frame الوسيط يقارب 1.19 ثانية وp95 يقارب 1.33 ثانية. build p50 عند المنتصف يقارب 312 ms، بينما raster p50 يقارب 50 ms؛ الجزء الأكبر من التأخير المرصود يقع في build/layout path وليس raster وحده.
2. **dense / middle هو ثاني موضع يحتاج مراقبة.** controller-to-frame p50 نحو 514 ms وp95 نحو 609 ms؛ build p50 نحو 150 ms وraster p50 نحو 26 ms.
3. **small وmedium أسرع بوضوح في warm-open** (p50 نحو 243–246 ms). medium يحتفظ بتكلفة تحرير ملحوظة في المنتصف (p50 نحو 325 ms).
4. **first_open_ms ليس cold app launch.** هو أول فتح لمسار المحرر بعد تهيئة التطبيق/قاعدة البيانات. ارتفاعه في large/dense (نحو 4.15/5.05 ثانية) إشارة تشخيصية منفصلة ولا يُخلط مع warm-open.
5. RSS delta الوسيط موجب وصغير نسبياً (نحو 0.87–3.44 MiB حسب Fixture)، لكن العينات الفردية تتضمن فروقاً سالبة وكبيرة بسبب سلوك الذاكرة/GC وتذبذب RSS. لا نستنتج منها تسرباً أو PSS أو ذاكرة WebView.
6. قيم warm-open FrameTiming وbuild لبعض التشغيلات تحتوي p95/max شاذاً أعلى بكثير من p50؛ تُحفظ كـtail latency حقيقية ولا تُخفى. يلزم النظر إلى p95 لا المتوسط وحده في المقارنة التالية.

### صلاحية خط الأساس وحدوده

تُقبل هذه النتائج كخط أساس TextField على **هذا الجهاز وهذا build mode وهذه Fixtures فقط**. لا تُعمم على أجهزة OEM أخرى أو iOS أو لوحات مفاتيح أخرى. القياس الآلي يغيّر TextEditingController ولا يلتقط keypress/IME/Composition/Autocorrect؛ كما أن Process RSS ليس Android PSS ولا WebView renderer memory. قياسات الكتابة اليدوية وتجربة IME تظل اختبار قبول منفصلاً قبل تعميم أي استنتاج على تجربة المستخدم.

### بوابة المقارنة التالية

- يجب أن تستخدم أول مقارنة CodeMirror نفس RMX3231 وAndroid 11 وProfile mode ونفس SHA-256 للـFixtures وحجم الشاشة/الكثافة وتعريفات القياس وأعداد العينات.
- يجب الإبلاغ عن p50 وp95 لكل Fixture وموضع تحرير، مع فصل controller-to-frame عن build وraster وRSS.
- لا يُعلن تحسن لمجرد تحسن warm-open إذا تراجع mid-edit p95 أو ظهرت خسارة في العربية/IME.
- لا تُغيّر Fixtures أو تخلط تشغيلات Debug/Release مع Profile baseline.
- P02.3 من ناحية **جمع خط الأساس** مكتملة. تبقى تجربة الكتابة اليدوية/IME واختبارات lifecycle الواردة في بوابات P01 شروط قبول مستقلة، وليست قياسات ضمن JSONL هذا.



## P02.4 — تثبيت قياس طبقة البيانات وفصلها عن أداء المحرر (21 ديسمبر 2026)

**الحالة: VERIFIED IN CI — EXISTING DATABASE BENCHMARK RETAINED.**

لم نكرر سيناريو قاعدة البيانات ولم نضف Benchmark موازياً. الاختبار القائم:
`test/performance/notes_performance_benchmark_test.dart`
ينشئ قاعدة SQLite مؤقتة عبر FFI، ويهيئ `NotesSchema` و`NotesSearchIndex` و`NotesRepository`، ثم يقيس:

- 64 صفحة × 96 فقرة = 6,144 فقرة.
- ست عمليات حفظ Markdown تدريجية مع التحقق من تغييرات صفوف SQLite.
- ست عينات بحث FTS، ودفعة معاينات للصفحات الـ64.
- ثلاث نوافذ تحميل للمجموعة (24 صفحة لكل نافذة).
- زمن seed والكتابة والبحث والمعاينات والنوافذ، وRSS للعملية.

### نتيجة تشغيل CI الأخير

على Linux GitHub Actions runner، في run `50757924899`، أظهر سجل الاختبار:

| القياس | النتيجة |
|---|---:|
| Seed dataset | 504.544 ms |
| Incremental writes p50 / p95 | 63.117 / 1,078.4 ms |
| FTS search p50 / p95 | 54.168 / 75.848 ms |
| Batch previews (64 pages) | 59.834 ms |
| Collection windows p50 / p95 | 16.668 / 18.351 ms |
| RSS delta | +29,806,592 bytes |
| SQLite row changes for six writes | 263 |

**تفسير وحدود:** هذه أرقام تشغيلية للـCI runner فقط؛ ليست خط أساس هاتف، ولا تقارن مباشرةً مع P02.3 Profile على RMX3231، ولا يجوز تحويلها إلى ادعاء أداء للمستخدم. قيم p95 للكتابة متذبذبة بسبب بيئة runner وعدد العينات الصغير؛ تحفظ للتشخيص ولا تتحول إلى budget ثابت. خط أساس واجهة المحرر يظل P02.3، وقياس التخزين يظل هذا الاختبار المستقل.

### قرار P02.4

- أُعيد استخدام Benchmark قاعدة البيانات القائم بدلاً من تكرار 64 صفحة و6,144 فقرة.
- بقيت SQLite/FTS/Repository خارج قياس Controller-to-frame في P02.3.
- لا توجد تغييرات على Schema أو Repository أو مسار الحفظ ضمن P02.4.
- لا تُستخدم أرقام CI لقياس سلاسة WebView أو CodeMirror على الهاتف.

**النتيجة:** يمكن الانتقال إلى الحزمة التالية بعد إبقاء قياسات UI وBridge وPersistence منفصلة. لا تعني هذه الخطوة أن CodeMirror قورن بـTextField؛ المقارنة تحتاج مسار قياس CodeMirror مستقلاً على الجهاز نفسه وبـFixtures وProfile methodology المطابقة.
