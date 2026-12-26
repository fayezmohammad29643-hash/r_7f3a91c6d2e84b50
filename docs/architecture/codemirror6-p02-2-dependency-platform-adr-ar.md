# P02.2 — تدقيق الاعتماديات والمنصات (ADR)

**التاريخ:** 21 ديسمبر 2026  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13 — Draft / Open / غير مدموج  
**النطاق:** تثبيت baseline الاعتماديات، قابلية إعادة بناء CI، توافق WebView/platform، التراخيص، وقياس الأصول الحالية.  
**النتيجة:** **PASS WITH RESTRICTIONS** — Android/CI مضبوط؛ iOS غير مهيأ وغير مثبت.

## 1. القرار التنفيذي

1. الإبقاء على `webview_flutter: 4.10.0` وفرض `webview_flutter_android: 4.10.1` للحفاظ على `minSdk 21`. لا ترقية إلى 4.10.2+ أو 4.14.x ضمن هذا القرار.
2. اعتماد `pubspec.lock` و`tool/codemirror6_spike/package-lock.json` كملفي lockfile ملتزمين في المستودع.
3. إلزام CI باستخدام `npm ci` و`flutter pub get --enforce-lockfile`، وعدم حل dependency graph من جديد أثناء كل تشغيل.
4. لا تغييرات على minSdk أو iOS deployment target؛ لا يوجد مشروع iOS قابل للبناء في المستودع الحالي.
5. لا إضافات إلى CodeMirror language packs أو JavaScript Math/Mermaid bundles في P02.2.
6. الاحتفاظ بخطي Playpen Sans وUthmanic كما هما؛ تضمين ترخيص Playpen وEULA خط Uthmanic مع التوزيع، دون إعادة تشكيل/تحويل ملف Uthmanic.

## 2. سلسلة الأدوات وملفات القفل

### 2.1 بيئة التحقق الفعلية

| المكوّن | القيمة المثبتة |
|---|---|
| Runner | GitHub Actions `ubuntu-latest` |
| Flutter في CI | `3.47.5` (stable) |
| Dart في CI | `3.13.4` |
| قيود pubspec | Dart `>=3.13.0 <4.0.0`، Flutter `>=3.47.0` |
| Node في CI | major `22` |
| npm lock format | `lockfileVersion: 3` |
| pub lock | 202 package entries، 34 direct main + 1 direct overridden |
| npm lock | 88 package entries؛ يتضمن direct dependencies وtransitives وoptional platform packages |

تم توليد الملفين على runner بأدوات المشروع الفعلية، وليس بكتابة إصدارات يدوية. سجّل bootstrap run `50733232647` نجاح حل الاعتماديات، وأظهر Flutter `3.47.5` / Dart `3.13.4`، وأن `flutter pub get --enforce-lockfile` مدعوم. انتهى bootstrap بنجاح وأنشأ الملفين من manifest الحالي.

### 2.2 إصدارات Flutter/Dart المقفلة

| الحزمة | التصنيف في lockfile | الإصدار المحلول |
|---|---|---:|
| `webview_flutter` | direct main | `4.10.0` |
| `webview_flutter_android` | direct overridden | `4.10.1` |
| `webview_flutter_platform_interface` | transitive | `2.15.1` |
| `webview_flutter_wkwebview` | transitive | `3.27.2` |
| `flutter_math_fork` | direct main | `0.7.4` |
| `mermaid_flutter` | direct main | `0.5.0` |
| `markdown` | direct main | `7.4.0` |
| `flutter_quill` | direct main | `11.6.0` |
| `dart_quill_delta` | direct main | `10.8.3` |

وجود `webview_flutter_wkwebview` في lockfile لا يعد دليلاً على وجود تطبيق iOS أو نجاح بناء iOS؛ هو dependency transitive فقط. وتبقى Quill/Delta ضمن اعتماديات التطبيق الحالية؛ لم تُحذف ولم يجر افتراض أنها أصبحت غير مستخدمة.

### 2.3 إصدارات npm المقفلة

الـmanifest يحتفظ بنطاقات semver المتعمدة، لكن lockfile يسجل graph دقيقاً. الإصدارات التي حلّها CI:

| الحزمة | الدور | الإصدار المقفل | الترخيص المعلن |
|---|---|---:|---|
| `@codemirror/lang-markdown` | Markdown language | `6.5.3` | MIT |
| `@codemirror/state` | editor state | `6.7.6` | MIT |
| `@codemirror/view` | DOM/editor view | `6.44.3` | MIT |
| `codemirror` | basic setup | `6.0.2` | MIT |
| `vite` | build tool (dev) | `6.4.6` | MIT |

ملف npm lock يسجل 88 package entries؛ بيانات الترخيص في graph المقفل موزعة إلى 86 MIT وواحد ISC وواحد BSD-3-Clause. هذا إحصاء للـnpm graph الحالي فقط وليس SBOM شاملاً لاعتماديات Flutter/Android.

## 3. قرار توافق WebView وAndroid

### 3.1 الدليل من المشروع

إعداد Android يتم إنشاؤه في Workflow بواسطة `flutter create` ثم تضبطه خطوة إعداد Android صراحة. ملف البناء الذي ينفذه CI يحدد:

- `minSdk = 21`
- `compileSdk = 36`
- `targetSdk = 34`

وقد بُني Android 32-bit Release APK بنجاح في P01؛ حجم artifact المرصود في baseline السابق 40.2 MB. لا يغيّر P02.2 هذا baseline أو إعدادات Android.

### 3.2 سبب pin وoverride

الإعداد الحالي ليس pin عشوائياً:

- نسخة `webview_flutter 4.10.0` تعرض دعماً لـAndroid SDK 21+ وiOS 12.0+ في بيانات إصدارها.
- `webview_flutter_android 4.10.2` يزيل مسار التوافق القديم للأجهزة ذات SDK الأقل من 24؛ لهذا فإن الانتقال من `4.10.1` إلى `4.10.2+` يتعارض مع `minSdk 21`.
- إصدار `webview_flutter 4.14.1` الحالي يعلن Android SDK 24+ وiOS 13.0+؛ لذلك لا يصلح كترقية آمنة مع حد Android الحالي.

**قرار ADR:** إبقاء core عند `4.10.0` والـAndroid implementation عند `4.10.1`. لا ترفع الإصدارات لمجرد توافر إصدار أحدث.

**شروط إزالة override أو رفع WebView:**
1. موافقة منفصلة وصريحة على رفع `minSdk` إلى 24 أو أعلى، بعد مراجعة أثر ذلك على دعم الأجهزة.
2. تحديث minSdk الفعلي في Android build workflow مع توثيق سبب التغيير.
3. تحديث WebView dependency pair مع إبقاء lockfile متسقاً.
4. نجاح format/analyze/tests وAndroid release build.
5. إعادة اختبار WebView lifecycle وIME/RTL على مصفوفة أجهزة Android ممثلة؛ لا يُعد نجاح جهاز واحد إثباتاً لكل OEM.
6. تحديث متطلبات iOS بصورة مستقلة بعد تهيئة iOS target.

## 4. حالة iOS والمنصات

لا يحتوي الفرع على `ios/Podfile` أو `Runner.xcodeproj/project.pbxproj` أو Xcode workspace قابل للبناء، ولا يوجد macOS/Xcode workflow، ولا نتيجة بناء iOS. المتوفر هو `ios/Runner/Info.plist` فقط. لذلك:

- **iOS deployment target: غير قابل للتحديد من المشروع الحالي.**
- **iOS build: غير منفذ وغير مثبت.**
- لا يجوز تحويل metadata التي يعلنها إصدار Flutter plugin إلى ادعاء بأن app target يستهدف iOS 12/13.
- إذا كان iOS ضمن نطاق التسليم، يجب استعادة/إنشاء منصة iOS وإضافة Podfile وXcode project/workspace وتحديد deployment target ثم تنفيذ build على macOS. لا تتضمن P02.2 إنشاء منصة iOS أو تغيير نطاق المنتج.

المنصة الوحيدة التي يثبتها build في هذا الفرع حالياً هي Android. أما الاختبار الميداني المسجل حتى الآن فهو realme C11 2021 / RMX3231 / Android 11 فقط؛ لا يعمم على بقية OEM أو iOS.

## 5. قابلية إعادة البناء في CI

قبل P02.2 كان كلا الملفين غائباً؛ كان CI يستخدم `npm install` و`flutter pub get` لحل graph جديد في كل تشغيل. أصبحت سياسة CI:

| الجانب | قبل | بعد |
|---|---|---|
| npm | `npm install` | `npm ci --no-audit --no-fund` |
| Flutter Pub | `flutter pub get` | `flutter pub get --enforce-lockfile` |
| npm cache key | `package.json` | `package-lock.json` |
| Flutter lock | غير ملتزم | `pubspec.lock` ملتزم |
| lock drift | ممكن بصمت | يفشل enforce-lockfile عند عدم تطابق lock |

تطبق السياسة في:
- `.github/workflows/codemirror6-spike-validation.yml`
- `.github/workflows/notes-validation.yml`
- `.github/workflows/build_apk.yml`

ويستخدم دليل Spike المحلي `npm ci` لبناء نفس dependency graph المسجل. تحديث الاعتماديات عملية مقصودة: تحديث manifest/lock، مراجعة diff، تشغيل tests/build، ثم commit للملفين معاً. لا ينفذ CI `pub upgrade` أو `npm install`.

## 6. مراجعة التراخيص

> هذه مراجعة هندسية أولية للبيانات المنشورة والملفات المحلية، وليست رأياً قانونياً أو بديلاً عن تجميع Notices/SBOM قبل النشر.

| المكوّن | الإصدار المستخدم | الترخيص/المصدر | الإجراء |
|---|---:|---|---|
| CodeMirror packages المذكورة أعلاه | المقفل في npm lock | MIT | الاحتفاظ بإشعارات حقوق النشر ونص MIT ضمن حزمة notices للنشر |
| Vite | 6.4.6 | MIT | أداة build وليست runtime feature |
| WebView Flutter | 4.10.0 | BSD-3-Clause | تضمين notices المطلوبة عند توزيع التطبيق |
| WebView Android implementation | 4.10.1 | BSD-3-Clause | تضمين notices المطلوبة |
| Flutter Math Fork | 0.7.4 | Apache-2.0 | الاحتفاظ بملف الترخيص والإشعارات ذات الصلة |
| Mermaid Flutter | 0.5.0 | MIT بحسب metadata المنشور للحزمة | الاحتفاظ بنص الترخيص ونسب المصدر؛ يعاد تدقيق الأرشيف المحدد عند تجهيز SBOM النهائي |
| Playpen Sans Arabic | ملف التطبيق الحالي | SIL Open Font License 1.1 | `assets/fonts/OFL.txt` موجود؛ الإبقاء على الترخيص وعدم بيع الخط منفرداً ومراعاة Reserved Font Names |
| Uthmanic Hafs | Version 2.2 | KFGQPC EULA من name-table في ملف TTF | أضيف `assets/data/uthmanic-hafs-v22-LICENSE.txt` بالنص المضمن كما هو؛ لا تعديل/تحويل/بيع للخط |

### ملاحظة خط Uthmanic

تم فحص بيانات TTF نفسها: الاسم الداخلي `kfgqpc_hafs_uthmanic_script`، النسخة 2.2، وحقوق 2010 لـKing Fahd Glorious Quran Printing Complex (KFGQPC). يسمح نص الاتفاقية باستخدام الخط ونسخه وتوزيعه مجاناً subject to conditions، ويحظر بيعه أو تعديله أو تغييره أو ترجمته أو reverse engineering ونحو ذلك. لذلك أبقينا ملف الخط byte-identical وأخرجنا نص الاتفاقية المصاحب من license-description metadata دون إعادة كتابة الشروط. توجد صياغة واسعة في بند منع إعادة إنتاج Font Software؛ تبقى مراجعة شروط إعادة التوزيع في سياق الإصدار التجاري/العام مطلوبة، ولا نسجل ذلك على أنه ترخيص OFL أو MIT.

لم ينفذ P02.2 تجميعاً شاملاً لكل تراخيص Dart/Android transitives في ملف NOTICE نهائي، ولا ينبغي اعتبار إحصاء npm وحده SBOM كاملاً. يُستكمل هذا قبل نشر artifact عام.

## 7. خط أساس حجم الأصول الحالي

القيم الآتية مأخوذة من build log لــCodeMirror الحالي ومن أحجام ملفات الخطوط في المستودع، قبل إضافة language packs أو حزم Math/Mermaid إلى WebView bundle:

| الأصل | الحجم الخام | الحجم المضغوط المسجل |
|---|---:|---:|
| `assets/codemirror6_spike/generated/editor.bundle.js` | 621.06 kB | gzip 212.97 kB |
| `assets/codemirror6_spike/generated/editor.css` | 0.47 kB | gzip 0.28 kB |
| `assets/fonts/PlaypenSansArabic.ttf` | 758,132 bytes | لم يقس gzip منفصلاً |
| `assets/data/uthmanic-hafs-v22.ttf` | 297,688 bytes | لم يقس gzip منفصلاً |

حجم الخطين الخام مجتمعين 1,055,820 bytes. هذه أرقام ملفات الأصول وليست APK delta؛ لا تجمع أو تقارن بأحجام APK دون توحيد طريقة القياس. Math/Mermaid dependencies موجودة حالياً في Flutter dependency graph، لكنها ليست إضافات JavaScript داخل CodeMirror bundle. لم يتم عزل مساهمة كل حزمة في حجم AOT/APK بهذه المرحلة؛ ذلك يتطلب build-size comparison controlled ولا يستنتج من إجمالي APK.

## 8. التغييرات التي نفذت

- إضافة `pubspec.lock` (حل CI).
- إضافة `tool/codemirror6_spike/package-lock.json` (npm lock v3).
- تحويل تثبيت npm إلى `npm ci` في workflows الثلاثة وربط cache بملف lock.
- تحويل Flutter dependency resolution إلى `flutter pub get --enforce-lockfile`.
- إضافة `pubspec.lock` إلى CodeMirror PR path filter.
- تحديث تعليمات spike المحلية إلى `npm ci`.
- تحسين تعليقات تثبيت WebView لتشرح minSdk والشرط لإزالة override.
- إضافة EULA المصاحب لخط Uthmanic المستخرج كما هو من بيانات الترخيص المضمنة.
- إضافة هذا ADR وتحديث execution guide.
- حذف workflow المؤقت الذي استخدم مرة واحدة لتوليد lockfiles.

**لم تتغير** ملفات Dart أو JavaScript أو الاختبارات أو generated editor assets أو minSdk/compileSdk/targetSdk. لم تنفذ أي ترقية dependency أو تبديل لمسار محرر الإنتاج.

## 9. شروط القبول والمتابعة

| الشرط | الحالة |
|---|---|
| جرد WebView/Flutter/Dart/npm بأرقام lockfile | PASS |
| وجود lockfiles ملتزمة | PASS |
| npm reproducible install عبر `npm ci` | PASS — مثبت في workflows الثلاثة على SHA `2c3f059` |
| Flutter reproducible install عبر `--enforce-lockfile` | PASS — مثبت في workflows الثلاثة على SHA `2c3f059` |
| Android minSdk وcompile/target من إعدادات build الفعلية | PASS |
| iOS deployment target وbuild فعلي | NOT VERIFIED — لا منصة iOS قابلة للبناء |
| مراجعة تراخيص CodeMirror/Markdown/Math/Mermaid/fonts | PASS WITH FONT REDISTRIBUTION NOTICE |
| قياس الأصول الحالية قبل التوسع | PASS |
| توثيق pins/overrides وشروط إزالتها | PASS |

### 9.1 نتائج CI النهائية على commit P02.2

تم فحص Jobs وSteps وLogs للتشغيلات الثلاثة المرتبطة بالـPR على SHA `2c3f059e7225bf915cd4b324212d79a7e9162a09`:

| Workflow | Run ID | النتيجة والتحقق |
|---|---:|---|
| CodeMirror 6 spike validation | `50733854793` | Success؛ `npm ci`، bundle تحقق، 5/5 npm tests، `flutter pub get --enforce-lockfile`، Dart analyze بلا مشاكل، و13 Dart tests ناجحة |
| Observant Notes - consolidated validation | `50733854696` | Success؛ `npm ci`، `flutter pub get --enforce-lockfile`، Flutter analyze بلا مشاكل، و514/514 Flutter tests ناجحة |
| Build Observant APK | `50733854678` | Success؛ `npm ci`، `flutter pub get --enforce-lockfile`، Flutter analyze بلا مشاكل، 514/514 tests، Android 32-bit Release APK بحجم 40.2 MB، ورفع artifact بنجاح |

Artifact البناء: `Observant-Release-32bit`، ID `17409836725`، ZIP بحجم 24,795,843 bytes. تخطي Telegram notification خطوة اختيارية مرتبطة بفرع `updates` وليس فشلاً في البناء أو الرفع.

ظهرت تحذيرات غير حاجبة من Node `punycode` وبعض استخدامات `url.parse()`، وتحذير GitHub Actions بشأن Actions v4 التي ما زالت تستهدف Node 20 ويُفرض عليها Node 24، إضافة إلى تعارض حفظ npm cache لأن تشغيلًا متوازيًا أنشأ المفتاح نفسه. لم تؤثر هذه التحذيرات على نتائج الاختبارات أو APK؛ تسجل للمراجعة الدورية ولا تستدعي ترقية Actions خارج نطاق القرار الحالي.

**القرار:** إغلاق مخرجات P02.2 على أساس Android/CI مع قيد iOS المعلن. يجوز بدء P02.3 ضمن Android فقط، ولا يجوز تقديم iOS على أنه مدعوم أو مثبت. تبقى قيود P01.4 الميدانية قائمة ويجب إغلاقها قبل P03 وفق P01.5.

## 10. المراجع

- WebView Flutter 4.10.0: https://pub.dev/packages/webview_flutter/versions/4.10.0
- WebView Flutter Android changelog: https://pub.dev/packages/webview_flutter_android/changelog
- WebView Flutter current platform support: https://pub.dev/packages/webview_flutter
- Flutter Math Fork 0.7.4: https://pub.dev/packages/flutter_math_fork/versions/0.7.4
- Mermaid Flutter: https://pub.dev/packages/mermaid_flutter
- CodeMirror npm package metadata: https://www.npmjs.com/package/@codemirror/lang-markdown
- CodeMirror State: https://www.npmjs.com/package/@codemirror/state
- CodeMirror View: https://www.npmjs.com/package/@codemirror/view
- CodeMirror wrapper: https://www.npmjs.com/package/codemirror
- Playpen Sans upstream: https://github.com/TypeTogether/Playpen-Sans
