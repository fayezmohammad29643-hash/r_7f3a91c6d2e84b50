# P02.3 — خط أساس أداء محرر TextField الحالي

**التاريخ:** 21 ديسمبر 2026  
**الفرع:** research/codemirror6-integration-architecture-20261219  
**PR:** #13 — Draft / Open / غير مدموج  
**الحالة:** **INSTRUMENTATION READY — PHYSICAL DEVICE RUN PENDING**

## القرار التنفيذي

تم تجهيز أداة Profile-mode قابلة للتكرار لقياس NoteMarkdownEditorScreen الحالي ومصدره الفعلي TextField. لم يتم اعتماد أرقام أداء بعد؛ لا يتوفر هذا التنفيذ على اتصال بالهاتف الفعلي المرجعي لإجراء القياس الميداني. لا تُعلن P02.3 مكتملة حتى تنتج الأداة نتائج على الجهاز نفسه الذي سيستخدم لاحقاً لقياس CodeMirror. لا تُستخدم أرقام CI Runner كأداء هاتف.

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

**لم تُسجل أرقام أداء فعلية بعد.** تظل قيم p50/p95 وFrameTiming/RSS في حالة PENDING إلى أن تُشغل الأداة على RMX3231 ثلاث مرات وتُضاف النتائج الخام وبيانات الجهاز إلى سجل baseline. الحالة الحالية جزئية ومقصودة: الأداة جاهزة، لكن بوابة القياس الميداني لم تُغلق.
