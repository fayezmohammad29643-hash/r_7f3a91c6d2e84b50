# جرد بيانات القرآن وعقودها — P01.1

**الحالة:** قيد التحقق؛ ليست وحدة مغلقة.  
**تاريخ الفحص:** 27 ديسمبر 2026  
**المستودع:** `fayezmohammad29643-hash/r_7f3a91c6d2e84b50`  
**فرع الأساس:** `research/codemirror6-integration-architecture-20261219`  
**HEAD الذي فُحصت عليه الشجرة ومصادر الكود المرجعية:** `aeb578afa0e2a9affd0b9c200803a7c81d61b039`  
**فرع التنفيذ:** `work/quran-three-package-implementation-20261227`  
**Commit تدقيق البيانات الحالي:** `1c8eb1ab03c0927550be7eef713149184031cbc7`  
**الدليل المعتمد:** `docs/architecture/quran-development-roadmap-v1-execution-details-ar.md`، الإصدار 1.0.

> يفرّق هذا التقرير بين السلامة البنيوية التي قاسها CI على الملفات الثنائية المضمّنة وبين أصالة النص وصحة الرواية ومصدر البيانات وترخيصها. شغّل GitHub Actions التدقيق الفعلي على `quran.sqlite` و`ar.saddi.sqlite`، واجتاز كلاهما `PRAGMA integrity_check` وعقود الأعمدة. لم تُنزّل موارد خارجية ولم يُتصل بـSupabase أو Quranpedia أو MP3Quran أو مستودع التخطيطات؛ لذلك لا تزال صلاحية تلك الموارد ومصادرها وحقوقها غير مثبتة.

## 1. النطاق والمنهج

تم فحص مسارات قواعد القرآن والمطابقة والتفسير والإعراب وأسباب النزول والتخطيط والقراء والتوقيتات، إضافة إلى `pubspec.yaml` وشجرة `assets/` وملف ترخيص خط حفص.

تم الفصل بين: (1) وجود الملف وحجمه وSHA-256 في Git، (2) عقد الاستدعاءات الظاهر في الكود، (3) نتيجة التدقيق البنيوي الآلي على Checkout حقيقي، و(4) إثبات المصدر/الإصدار/الترخيص الخارجي. البنود الثلاثة الأولى موثقة أدناه؛ أما الرابع فلا يمكن استنتاجه من رابط عام أو من نجاح SQLite.

## 2. الأصول الموجودة في Git

الأحجام التالية من Git Tree على HEAD أعلاه، وليست قياساً من المصدر الأصلي.

| المسار | الحجم | الاستعمال/الملاحظة |
|---|---:|---|
| `assets/data/quran.sqlite` | 1,581,056 bytes | قاعدة حفص الافتراضية التي ينسخها `QuranDbService` |
| `assets/data/ar.saddi.sqlite` | 2,535,424 bytes | قاعدة تفسير السعدي التي يفتحها `TafsirDbService` |
| `assets/data/uthmanic-hafs-v22.ttf` | 297,688 bytes | خط حفص الافتراضي |
| `assets/data/uthmanic-hafs-v22-LICENSE.txt` | 1,267 bytes | ترخيص خط KFGQPC المرفق |
| `assets/data/reciters-index.json` | 231,877 bytes | فهرس قراء مع بيانات مصدر وترخيص داخل JSON |
| `assets/fonts/PlaypenSansArabic.ttf` | 758,132 bytes | خط واجهة عام، وليس خط مصحف |
| `assets/fonts/OFL.txt` | 4,492 bytes | ملف ترخيص الخط العام |
| `assets/audio/.gitkeep` | 81 bytes | لا توجد ملفات صوتية مضمّنة في الشجرة |

يوجد أيضاً `assets/data/muslim_life.json` بحجم 337,774 bytes؛ لم يثبت من مسارات خدمات القرآن التي فُحصت أنه أصل نص قرآني أو أحد عقود P01. `pubspec.yaml` يضم `assets/data/` و`assets/audio/`، ويعرّف خط Hafs من المسار المذكور. هذا يثبت تسجيل الأصول لا سلامتها أو صحة محتواها.

### 2.1 موارد غير مضمّنة

تظهر في Git Tree الحالية قاعدة `assets/data/ayah_mapping.sqlite` بحجم 311,296 بايت، كما توجد نسخة في جذر المستودع `ayah_mapping.sqlite` لها Git blob SHA نفسه؛ أي إن النسختين متطابقتان بايتياً في Git. لا تظهر `assets/data/layouts/` وملفات `page_NNN.json`، أو قواعد وخطوط Warsh/Qaloun/Douri، أو قواعد E3rab/Asbab، أو ملفات MP3 وتوقيتات JSON. بعضها يُنزّل أثناء تشغيل التطبيق؛ الغياب من Git لا يثبت عدم توافره حياً.

### 2.2 نتائج التدقيق البنيوي الفعلي

نفّذ Workflow `Quran data inventory and SQLite audit` على commit `1c8eb1ab03c0927550be7eef713149184031cbc7` مرتين: تشغيل Push رقم `52152145324` وتشغيل Pull Request رقم `52152150828`. انتهى كلاهما `success`، واجتازت خطوات الاختبارات والتدقيق ورفع Artifact. التقرير الآلي يبين:

| القاعدة/الجدول | الصفوف | NULL الفعلية | نتيجة السلامة/العقد |
|---|---:|---|---|
| `quran.sqlite / ayat` | 6,236 | `surah=0`, `ayah=0`, `text=0`, `page=0`, `juz=0` | `integrity_check=ok`؛ `foreign_key_check=0`؛ عقد الأعمدة مكتمل |
| `ar.saddi.sqlite / ayah` | 6,236 | `surah=0`, `ayah=0`, `text_id=0` | `integrity_check=ok`؛ `foreign_key_check=0`؛ عقد الأعمدة مكتمل |
| `ar.saddi.sqlite / texts` | 5,785 | `id=0`, `text=0` | الجدول والعمودان موجودون |
| `ar.saddi.sqlite / edition` | 1 | `identifier=0`, `language=0`, `name=0`, `english_name=0` | سجل edition واحد |

قاعدة `quran.sqlite` تحتوي 6,236 آية على 114 سورة (1–114)، والمدى المرصود لأرقام الآيات 1–286، والصفحات 1–604، والأجزاء 1–30. لم يكشف الفحص مجموعات مكررة من `(surah, ayah)`، ولا أرقام سور مفقودة، ولا فجوات داخلية في ترقيم الآيات لأي سورة. المفتاح الأساسي مركب من `(surah, ayah)`. الحقلان `page` و`juz` قابلان لـNULL في تعريف الجدول، لكن عدد القيم NULL الفعلي في كليهما صفر.

قاعدة `ar.saddi.sqlite` لا تعلن Foreign Key بين `ayah.text_id` و`texts.id`؛ لذلك أضاف التدقيق فحص JOIN يدوي لهذه العلاقة، وكانت السجلات اليتيمة `0`. هذا الفحص لا يثبت فك ضغط كل BLOB أو سلامة كل نص تفسير.

هذه النتائج تثبت الاتساق البنيوي والتغطية العددية الأساسية فقط، ولا تقارن نص المصحف مع مصدر مصدّق أو مرجع خارجي لعدد آيات كل سورة، ولا تثبت الرواية أو مصدر النسخة أو ترخيصها.


## 2.3 تدقيق المصدر والترخيص — متابعة 27 ديسمبر 2026

أُعيد فحص سجل Git للموردين المضمّنين، وعقود الاستدعاء الفعلية، والروابط المصرح بها في الكود، ثم قورنت الادعاءات مع صفحات المصادر الرسمية المتاحة. يجب التفريق بين «وجود مصدر محتمل يطابق الوصف» و«إثبات أن الملف الثنائي الحالي مشتق منه دون تغيير». لا يوجد في Git history قبل هذه المتابعة سوى Commit استيراد واحد للأصول الثلاثة: `ad848444acbb08ee13a7e813a054109f93231070` برسالة `chore: import sanitized development snapshot`. لا يحتوي هذا السجل على مصدر تنزيل أو إصدار أو checksum أصلي أو سجل تحويل؛ لذلك لا يثبت منشأ أي قاعدة بيانات.

| الأصل | الدليل المتاح | ما ثبت | ما لم يثبت / القرار |
|---|---|---|---|
| `assets/data/quran.sqlite` | 6,236 صفاً في `ayat`؛ SHA-256 مسجل في §2.2؛ لا يوجد ملف مصدر أو Manifest أو attribution ملازم للقاعدة | سلامة SQLite وعقد المستهلك الحالي فقط؛ نموذج الرواية يسميها حفص | لا يمكن نسبتها إلى Tanzil لمجرد تطابق العدد أو وصف النص. Tanzil يتيح نص Uthmani الإصدار 1.1 ويشترط إبقاء النص حرفياً دون تغيير، وإظهار المصدر والرابط وإشعار الحقوق؛ لكن لم نحصل على ملف المصدر المطابق ولم نقارن الآيات الـ6,236 حرفياً. لا نعتمد Tanzil كمصدر لهذه القاعدة قبل المقارنة وإثبات سلسلة التحويل. |
| `assets/data/ar.saddi.sqlite` | 6,236 صف `ayah`، و5,785 صف `texts`، وedition واحد؛ BLOBs مضغوطة Brotli وفق المستهلك | سلامة SQLite وربط `text_id` البنيوي؛ اسم الخدمة والملف يشيران إلى تفسير السعدي | لم يثبت ناشر النسخة الرقمية أو الطبعة أو الإصدار أو شروط إعادة توزيع هذا الـSQLite. توجد بيانات عامة تنسب corpus رقمي للسعدي إلى مركز تفسير للدراسات القرآنية تحت CC BY 4.0، لكنها لا تثبت أن BLOBs في هذا الملف هي تلك النسخة أو أنها مطابقة لها؛ لا يجوز نقل ترخيص corpus مرشح إلى ملفنا دون مقارنة النصوص وسلسلة التحويل. |
| `assets/data/uthmanic-hafs-v22.ttf` | ملف ترخيص مرافق فعلياً؛ SHA-256 للخط والترخيص في §2.2 | نص الترخيص المرفق ينسب الملكية إلى KFGQPC ويمنح استخداماً ونسخاً وتوزيعاً مجانياً بشروط؛ يمنع البيع والتعديل والترجمة والهندسة العكسية، ويطلب إبقاء الملف كما هو | الترخيص المرفق دليل محلي أقوى من مجرد رابط، لكن لا يثبت بذاته سلسلة الحصول على النسخة أو أن الملف لم يتغير عن النسخة المرخصة. احتفظ بالترخيص مع الخط ولا تعمم شروطه على النص أو قواعد البيانات أو خطوط الروايات الأخرى. |
| `ayah_mapping.sqlite` | `AyahMappingService` يطلب الملف من Supabase Storage bucket `other` والمسار `ayah_mapping.sqlite`; الجدول المطلوب `ayah_hafs_map`; الأعمدة المستهلكة `edition_id, surah, ayah, hafs_ayah` | عنوان المورد وعقد الاستعلام الحاليان مثبتان من الكود في `lib/core/database/ayah_mapping_service.dart` و`lib/core/database/supabase_other_storage_service.dart` | المورد غير موجود في Git، ولم يتم تنزيله أو فحصه في هذه المتابعة. لا نملك بيان ناشر/إصدار/ترخيص أو manifest أو checksum أو Schema فعلياً أو coverage. أرقام editions (1–4) في `_resolveEditionId` افتراضات كود وليست حقيقة مثبتة من قاعدة البيانات. لا يجوز اعتمادها أو تعديل fallback قبل فحص المورد والـFixtures. |

### مصادر خارجية راجعتها وحدود الاستدلال

1. Tanzil — [Text License](https://tanzil.net/docs/Text_License)، [Download](https://tanzil.net/pub/download/index.php)، [Text Updates](https://tanzil.net/docs/text_updates)، و[Uthmani description](https://tanzil.net/docs/uthmani). المصدر الرسمي يحدد الإصدار 1.1 (12 فبراير 2021) وشروط النقل الحرفي ونسب المصدر والرابط وإبقاء إشعار الحقوق. هذه شروط المصدر المرشح، وليست إثباتاً أن `quran.sqlite` الحالي مشتق منه.
2. Tafsir Center — [tafsir-mcp-data pinned revision](https://huggingface.co/datasets/tafsircenter/tafsir-mcp-data/tree/dbbfa77518a724a10e72d8d7fd48d2d36a50fa9e) و[project documentation](https://github.com/tafsircenter/tafsir-mcp). المواد المنشورة عن corpus السعدي تشير إلى CC BY 4.0 ونسبة المحتوى إلى المركز. لم يثبت التطابق بين هذا corpus وBLOBs في قاعدة التطبيق، لذا لا يسجل ذلك كترخيص معتمد لملف `ar.saddi.sqlite`.
3. KFGQPC — الدليل المعتمد حالياً هو ملف `assets/data/uthmanic-hafs-v22-LICENSE.txt` المرفق مع الخط نفسه. لا يُستنتج منه ترخيص أي أصل آخر.

### نتيجة محاولة التحقق من المورد الخارجي

تم تثبيت URL من الكود على أنه public object:
`https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/other/ayah_mapping.sqlite`.

لم تُرجع بيئة الفحص محتوى الملف الثنائي عند محاولة فتح هذا العنوان، ولم يتوفر في سياق المستودع موصل Supabase/Storage أو artifact سابق يحتوي القاعدة. لذلك لم تُنفذ أي استعلامات على Mapping ولم يُنزّل ملف بديل ولم تُستخدم بيانات اعتماد أو مفاتيح. تعذر الوصول من أداة الفحص لا يثبت أن الكائن غير موجود أو أن المشروع مغلق؛ يظل توافره وصحته غير محسومين.

### القرار المعماري بعد التدقيق

- لا تغيّر `_resolveEditionId` أو `getHafsAyahs` أو fallback الآن؛ تعديل السلوك قبل معرفة بيانات editions وتغطيتها قد يبدل تخميناً قائماً بتخمين آخر.
- لا تستبدل قاعدة القرآن أو تفسير السعدي بمصدر عام مرشح. تطابق الصفوف أو الاسم أو الحجم لا يثبت التطابق النصي أو الترخيص.
- لا تضف attribution على أنه حقيقة نهائية قبل إثبات أصل الملف؛ سجّل المصدر المرشح ومتطلبات نسبه فقط.
- لا تُغلق P01.1، ولا تبدأ P01.2. بوابة الانتقال المطلوبة هي الحصول على المصدر/النسخة/الترخيص، ثم مقارنة محتوى القاعدتين المضمّنتين بالمصدر المثبت، والحصول على Mapping الفعلي وفحص Schema والـeditions والصفوف والتغطية والتكرارات والمطابقات المتعددة والـranges وFixtures معروفة المصدر.
- إذا تعذر توفير مصدر Mapping وملفه أو صلاحية قراءة الكائن، فالخطوة الصحيحة هي طلب وصول قراءة محدود أو نسخة مؤرشفة من مالك المورد؛ لا تُنشأ قاعدة بديلة ولا تُخمن mappings.

## 3. عقود قواعد البيانات المستنتجة من المستهلكين

هذه متطلبات الاستعلامات الحالية؛ نتائج القاعدتين المضمّنتين موثقة في §2.2، بينما تبقى قواعد الموارد الخارجية غير مفحوصة.

### 3.1 نص القرآن — `assets/data/quran.sqlite`

المستهلك: `QuranDbService` في `lib/core/database/quran_db_service.dart`.

- الجدول: `ayat`؛ الأعمدة المستخدمة: `surah`, `ayah`, `page`, `juz`, `text`.
- الاستعلامات تستخرج `MAX(page)` وإحصاءات السور، وتقرأ آيات السورة/الصفحة/الجزء بترتيب السورة والآية.
- القاعدة الافتراضية تُنسخ إلى مجلد قواعد التطبيق وتفتح بوضع `readOnly: true`.
- `loadDynamicIndex` يضع 604 كقيمة fallback إذا غاب `MAX(page)`؛ هذا ليس إثباتاً لقيمة القاعدة.

أداة التدقيق المضافة تفحص وجود الجدول والأعمدة، `integrity_check`, `foreign_key_check`, أعداد الصفوف وNULL والمدى العددي، تكرار `(surah, ayah)` والفجوات الداخلية لكل سورة. على الملف الحالي: 6,236 صفاً، 114 سورة، لا تكرار ولا فجوات داخلية، و0 قيم NULL في الأعمدة الخمسة. سلامة SQLite لا تثبت أصالة النص أو صحة الرواية.

### 3.2 تفسير السعدي — `assets/data/ar.saddi.sqlite`

المستهلك: `TafsirDbService` في `lib/core/database/tafsir_db_service.dart`.

- `ayah`: `surah`, `ayah`, `text_id`.
- `texts`: `id`, `text`.
- الربط `texts.id = ayah.text_id` مع مطابقة السورة والآية.
- يتعامل المستهلك مع النص المضغوط ويستخدم `AyahMappingService` للروايات غير حفص.

أكد CI أن الجدولين والعقد موجودان: 6,236 صفاً في `ayah` و5,785 في `texts` وسجل واحد في `edition`، مع صفر NULL في أعمدة هذه الجداول. ولأن القاعدة لا تعلن FK لـ`ayah.text_id`, نفّذ التدقيق JOIN يدوياً وكانت المراجع اليتيمة صفرًا. هذه نتيجة ربط بنيوية ولا تثبت سلامة فك ضغط كل سجل أو مصدر التفسير وترخيصه.

### 3.3 مطابقة الآيات — `ayah_mapping.sqlite`

المستهلك: `AyahMappingService` في `lib/core/database/ayah_mapping_service.dart`.

- الاسم المحلي: `ayah_mapping.sqlite`؛ Bucket التخزين عبر `SupabaseOtherStorageService`: `other`، والمسار `ayah_mapping.sqlite`.
- الجدول المطلوب: `ayah_hafs_map`؛ الأعمدة المستهلكة: `edition_id`, `surah`, `ayah`, `hafs_ayah`.
- معرفات editions في `_resolveEditionId`: Hafs=1، Warsh=2، Qaloun=3، Douri=4.
- ترتيب نتائج المطابقة `ORDER BY hafs_ayah ASC`.
- `_validateMappingDatabase` يتحقق حالياً من وجود اسم الجدول فقط؛ لا يفحص الأعمدة أو القيود أو التكرار أو النطاقات أو تغطية كل الروايات.

**خطر P01.2 المثبت في HEAD:** إذا كان معرف الرواية غير مدعوم، أو لم توجد صفوف، أو وقع استثناء، ترجع `getHafsAyahs` رقم الآية الخام. هذا السلوك لم يُعدّل في P01.1 ويمنع اعتبار Mapping آمناً قبل معالجة الوحدة التالية.

### 3.4 قواعد التفسير المنزلة — Quranpedia

المستهلك: `QuranpediaTafsirService` في `lib/core/database/quranpedia_tafsir_service.dart`.

- مصدر التنزيل البرمجي: `https://api.quranpedia.net/dumps/tafsir-book-{bookId}.json.gz`.
- ينشئ التطبيق قاعدة محلية بجداول `tafsir_entries` و`tafsir_entry_ayahs`؛ ويستخدم الأخير `surah`, `ayah`, `entry_id` للربط.
- يوجد مسار توافق لجدول legacy `ayat_tafsir`؛ لا يعني ذلك أن جميع قواعد الكتب الخارجية تشترك في Schema موحد.
- يعتمد الربط على `AyahMappingService`.

لم يُنزّل dump في هذه الوحدة، وبنية الاستيراد المحلية ليست دليلاً على بنية كل مصدر خارجي.

### 3.5 قواعد الإعراب

المستهلك: `QuranpediaE3rabService` في `lib/core/database/quranpedia_e3rab_service.dart`.

الملفات المعرفة في الكود: `e3rab_al_daass.sqlite`, `e3rab_al_mujtaba.sqlite`, `e3rab_al_nahhas.sqlite`, `e3rab_al_tibyan.sqlite`. روابطها كائنات عامة في مشروع Supabase `vqtgwxpcynsqgnxltdid` ضمن مسار `E3rab`.

التحقق البرمجي يتوقع الجداول `book`, `entries`, `texts`, `ayah_entries`, `ayahs`. الاستعلام يربط `ayah_entries` بـ`entries` ثم `texts` ويطلب السورة والآية، بعد المرور عبر Mapping. لم يتم جلب الملفات أو تدقيق Schema الفعلي أو النصوص المضغوطة.

### 3.6 قواعد أسباب النزول

المستهلك: `AsbabDbService` في `lib/core/database/asbab_db_service.dart`.

الملفات المحلية: `asbab_al_wahidi.sqlite` و`sahih_asbab_al_nuzul.sqlite`. التحقق يتوقع الجداول `ayah_links`, `asbab`, `texts`، ويربط `ayah_links.asbab_id` مع `asbab.id` ثم `asbab.text_id` مع `texts.id`، ويطابق السورة والآية. الملفات غير مضمنة، وتستخدم خدمة التخزين `other`.

لم يتم جلب القواعد أو التحقق من مصدرها وإصدارها وترخيصها أو سلامة كل نص مضغوط.

## 4. الروايات والخطوط

يعرف `QuranRiwayah` في `lib/features/quran/models/quran_riwayah_model.dart` أربع روايات:

| المعرّف | قاعدة النص | الخط | مصدر الملف وفق الكود |
|---|---|---|---|
| `hafs` | `quran.sqlite` | `uthmanic-hafs-v22.ttf` | أصول مضمّنة |
| `warsh` | `quran_warsh.sqlite` | `uthmanic-warsh-v21.ttf` | Supabase public storage / `mushafs` |
| `qaloun` | `quran_Qaloun.sqlite` | `uthmanic-qaloun-v21.ttf` | Supabase public storage / `mushafs` |
| `douri` | `quran_Al-Douri.sqlite` | `uthmanic-douri-v20.ttf` | Supabase public storage / `mushafs` |

`QuranDbService.isRiwayahDownloaded` يكتفي بوجود الملفين واجتياز حد أدنى للحجم. و`downloadRiwayah` يكتب قاعدة النص ثم الخط كلّاً إلى المسار النهائي دون manifest يثبت الإصدار أو Hash أو توافق الزوج. هذه فجوة P01.3؛ لم يتغير منطق التنزيل في P01.1.

ملف `assets/data/uthmanic-hafs-v22-LICENSE.txt` ينسب الخط إلى مجمع الملك فهد لطباعة المصحف الشريف (KFGQPC)، ويمنح إذناً مجانياً للاستخدام والنسخ والتوزيع بشروط، منها منع بيع برنامج الخط أو تعديله أو ترجمته أو عكس هندسته، ويقدم الخط كما هو دون ضمان. يجب إبقاء الترخيص مع الخط. لا يمتد هذا الترخيص تلقائياً إلى قاعدة `quran.sqlite` أو الخطوط الأخرى. لم يظهر ملف ترخيص مستقل لقاعدتي القرآن والسعدي أو لخطوط الروايات المنزلة.

## 5. تخطيطات الصفحات

المستهلك: `QuranLayoutService` في `lib/features/quran/models/quran_page_layout_model.dart`.

- المصدر البعيد في الكود: `https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/main/output`.
- الملف البعيد: `<riwayah>/pages/page_NNN.json`؛ مسار asset الاحتياطي المتوقع: `assets/data/layouts/<riwayah>/page_NNN.json`.
- التخزين المحلي الدائم: `mushaf_layouts/<riwayah>` داخل مجلد التطبيق.
- JSON يقبل object يحوي `lines` أو list مباشرة. حقول الحدود: `first_word` أو `start` و`end_word` أو `end`؛ ومحتوى الحدود `type`, `surah`, `ayah`, `number` أو `wordIndex`. الحقول الهندسية: `line`, `y_top`, `y_bottom`, `x_start`, `x_end`.
- المزامنة الخلفية تمر على الصفحات 1–604، إضافة إلى الجلب عند الحاجة.

لم تظهر أصول `assets/data/layouts/`. ولا يوجد في العقد الحالي manifest يثبت إصدار النص والخط أو Hash الصفحة أو اكتمال الصفحات أو توافق الرواية. عدّ الملفات لا يثبت صحة محتواها. هذه فجوات P01.4.

## 6. القراء والصوت والتوقيتات

### فهرس القراء

`assets/data/reciters-index.json` يحتوي `schema: /v1/reciters`, المصدر `https://quranpedia.net`, النسخة `2026-08-25`، 253 مجموعة و359 سجل قارئ بعد تسطيح المجموعات. الحقول تشمل `id`, `name`, `surahs_list`, `timing_url`, `server`, `rawi`, `recitation_type`, `classification`. فحص JSON المباشر وجد 359 معرفاً فريداً، ولا توجد سجلات تفتقد الحقول الأساسية المذكورة.

بيانات الترخيص داخل JSON تصف استخدام الفهرس داخل التطبيقات والمواقع وأدوات البحث بأنه مجاني دون اشتراط Attribution، بينما إعادة نشر مجموعة البيانات القابلة للتنزيل تتطلب نسبة Quranpedia ورابطها وذكر الإصدار. ويحتوي الملف أيضاً إسنادات إلى Quranic Arabic Corpus (GPL) وQuranic Treebank (MIT) لمجالات محددة؛ لا يجوز تعميم هذه البنود على ملفات أخرى دون إثبات الاشتقاق.

لم يثبت أن `QuranRecitersService` يقرأ هذا JSON؛ إذ يعرض `QuranReciter` قوائم ثابتة ضمن `quran_reciter_model.dart`. يلزم Consumer Audit قبل توحيد المصدرين أو حذف أحدهما.

### الصوت والتوقيت

لا توجد ملفات MP3 أو توقيتات JSON في Assets؛ `assets/audio/` يحتوي `.gitkeep` فقط. يحفظ `QuranRecitersService` التنزيلات في `quran_audio/reciter_<id>/` بأسماء `<NNN>.mp3` و`<NNN>_timing.json`، ويشتق URL الصوت من `serverUrl` ويستعلم `https://www.mp3quran.net/api/v3/ayat_timing?surah=<surah>&read=<readId>`.

عقد `QuranAyahTiming` في `lib/core/services/quran_ayah_timing.dart` يستخدم `ayah`, `start_time`, `end_time` كأعداد صحيحة، ويرفض الفواصل غير الصحيحة والتكرار والتداخل. يوجد تحويل خاص لـ`readId == 118` في الفاتحة بين ترقيم API وترقيم المصحف. الاختبار المرتبط حالياً هو `test/core/services/quran_ayah_timing_test.dart`؛ لا توجد ملفات اختبار بأسماء Quran/Ayah/Riwayah/Tafsir/Asbab/E3rab أخرى في شجرة `test/` على HEAD المرجعي، دون الجزم بعدم وجود تغطية غير مباشرة.

توافر الخوادم وصحة التوقيتات وحقوق إعادة توزيع الصوت لم تتحقق. نجاح تنزيل MP3 لا يثبت تنزيل توقيت صالح معه.

## 7. سجل المصادر والحقوق

| المورد | الدليل المتاح | الإثبات المفتوح |
|---|---|---|
| نص حفص | قاعدة محلية وجدول مستهلك `ayat` | المصدر الأصلي، الإصدار، Hash موثوق من الناشر، الترخيص، والتدقيق النصي |
| تفسير السعدي | قاعدة محلية وعقد `ayah`/`texts` | مصدر النسخة، الإصدار، الترخيص، ونتيجة SQLite |
| خط حفص | ملف TTF وترخيص KFGQPC | توافق إصدار الخط مع النص والتخطيط |
| قواعد/خطوط Warsh/Qaloun/Douri | روابط Supabase وأسماء ملفات ثابتة بالكود | التوافر والـHash والـSchema والترخيص والتوافق الزوجي |
| Mapping | Bucket `other` ومسار القاعدة وعقد الاستعلام | قاعدة حية، إصدارها، تغطية الروايات، صحة الصفوف، والتعدد والترخيص |
| كتب التفسير | Quranpedia dump endpoint وعقد الاستيراد | نسخة وترخيص كل كتاب وسلامة البيانات والربط |
| كتب الإعراب | روابط Supabase وعقد الجداول | كل ملف حي ومصدره وإصداره وترخيصه وسلامة محتواه |
| أسباب النزول | اسما قاعدتين وعقد الجداول | الملفات الحية والمصادر والإصدارات والتراخيص |
| التخطيطات | GitHub Raw URL وعقد JSON وصفحات 604 | المصدر المثبت والـHash والترخيص وتوافق كل رواية |
| فهرس القراء | Quranpedia metadata version 2026-08-25 | حداثة البيانات ومصدر كل سجل والمستهلك الفعلي |
| الصوت والتوقيت | MP3Quran URLs وعقد JSON | توافر API وصحة البيانات وشروط إعادة التوزيع |

الرابط العام ليس إثباتاً لحق إعادة التوزيع. كما أن ترخيص فهرس القراء لا يرخص تلقائياً قواعد النص أو الكتب الأخرى.

## 8. أداة التدقيق والاختبارات المضافة

`tool/quran_data_audit.py` أداة Python بمكتبات قياسية فقط؛ تفتح قواعد SQLite للقراءة فقط ولا تنزل أو تعدل أصول التطبيق. تنتج تقرير JSON بحجم الأصول وSHA-256، وبنية JSON، وملخص فهرس القراء والتكرارات، وكائنات `sqlite_master` والجداول والحقول وأنواعها وnullability والمفاتيح الأساسية والفهارس وعدد الصفوف، وعدد NULL لكل عمود، ونتائج `integrity_check` و`foreign_key_check`، وعقود الأعمدة المطلوبة، وفحوص العلاقات المرجعية غير المعرّفة كـFK، ومدى الآيات/السور/الصفحات/الأجزاء، والتكرار والفجوات، وغياب Mapping/Layout assets.

`.github/workflows/quran-data-audit.yml` يشغل اختبارات الأداة ثم يفحص الملفات الموجودة فعلياً في Checkout، ويطبع JSON ويرفعه كـArtifact لمدة 14 يوماً. يعمل عند Push على فرع البحث وفرع التنفيذ، وPull Request المتجه إلى فرع البحث، مع `contents: read` فقط.

اختبارات الأداة الستة:

- فحص Schema وجدول `ayat` ومؤشرات المدى.
- رفض الأعمدة المطلوبة الناقصة.
- تلخيص مجموعات فهرس القراء وكشف المعرفات المكررة.
- جرد الأصول والإبلاغ عن فجوات Mapping/Layout في بيئة اختبارية.
- فشل التدقيق عندما تغيب قاعدة بيانات مضمّنة مطلوبة.
- كشف المراجع اليتيمة في علاقة `ayah.text_id` مع `texts.id` حتى عند عدم وجود FK معلن.

نتيجة GitHub Actions على commit `1c8eb1ab03c0927550be7eef713149184031cbc7`: Push run `52152145324` وPR run `52152150828` كلاهما `success`. اجتازت الاختبارات الستة، والتدقيق على ملفات القواعد الحقيقية، ورفع Artifact. SHA-256 للأصول الأساسية:

| الملف | SHA-256 |
|---|---|
| `assets/data/quran.sqlite` | `8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc` |
| `assets/data/ar.saddi.sqlite` | `69712d35355053f4f3e1fdaf464930d4a15e016872961c54da6afb8eac2cfb07` |
| `assets/data/reciters-index.json` | `c73687b19b7eae3af732fc8728e0418bd6f5dda3067d4d0e309a08f8e5341b41` |
| `assets/data/uthmanic-hafs-v22.ttf` | `a6e59510dcaf3ec99db49427321a035ed94af555ffc7d27e7f430b5fd5e179f8` |
| `assets/data/uthmanic-hafs-v22-LICENSE.txt` | `21b6e849a162842c1eb3c214372e028e44734865c8bc2b88d55e574f04c90b73` |

Artifact تشغيل Push: `quran-data-audit-1c8eb1ab03c0927550be7eef713149184031cbc7`، Artifact ID `17991983930`، حجمه 4,506 bytes.

حدود الأداة: لا تتحقق من صحة النص الديني أو أصالة الرواية أو الترخيص، ولا تتصل بالمصادر الخارجية، ولا تفحص قواعد وخطوط الروايات غير المضمّنة، ولا تثبت سلامة كل نص مضغوط. نجاح CI البنيوي ليس إغلاقاً لكل متطلبات P01.1.

## 9. الحالة وبوابات الانتقال

| بند P01.1 | الحالة |
|---|---|
| جرد الأصول وأحجامها من Git | تم |
| تحديد مستهلكي الأصول وعقود SQL/JSON الظاهرة | تم للمسارات المذكورة |
| توثيق الموارد غير المضمّنة | تم؛ تحقق المصادر الخارجية مفتوح |
| أتمتة SQLite integrity/schema/row/null/relationship inventory | تم؛ تشغيل Push وPR ناجحان على الملفات الحقيقية، و6 اختبارات ناجحة |
| إثبات مصدر وإصدار وترخيص نص القرآن وتفسير السعدي | مفتوح؛ Tanzil وTafsir Center مصادر مرشحة فقط، ولا يوجد تطابق مثبت مع الملفات الثنائية الحالية |
| فحص Mapping البنيوي ومطابقات أهداف حفص | تم على الملف المضمّن: SQLite سليمة، 25,116 صفاً، 4 edition IDs متوافقة مع كتالوجها، ولا توجد أهداف حفص مفقودة؛ المقارنة مع قواعد الروايات المصدرية وحقوق المصدر ما زالت مفتوحة |
| فحص قواعد وخطوط الروايات الثلاث | مفتوح؛ لا تنزيل دون مصدر وترخيص مثبتين |
| التحقق من مصدر وحقوق التخطيطات | مفتوح |
| إثبات المستهلك الفعلي لفهرس القراء | يحتاج Consumer Audit إضافياً |
| Fixtures موثقة المصدر لكل رواية | مفتوح إلى حين تثبيت المصادر |

**قرار الانتقال:** اجتازت قواعد SQLite المضمّنة وتحقق Mapping البنيوي بواباتها الآلية الحالية. قاعدة Mapping متوافقة مع أعمدة الاستدعاء ومعرّفات الإصدارات الأربعة، وكل أهداف حفص المشار إليها موجودة في `quran.sqlite`. لكن P01.1 لا يُغلق بعد: لا تزال مقارنة مصدرية مستقلة مع قواعد Warsh/Qalun/Douri، وإثبات provenance وإصدار وترخيص قواعد النص والتفسير وMapping، وبيانات التخطيطات وحقوقها، مفتوحة. لا يبدأ P01.2 قبل إتاحة قواعد الروايات المصدرية أو حزمة إعادة بناء قابلة للتكرار مع سكربتات التحقق، ومقارنة تغطية كل آية ومطابقات النص/الحدود. ولا يبدأ P01.3 قبل إثبات مصادر وإصدارات وتراخيص قواعد وخطوط الروايات. يظل P01.4 معتمداً على إثبات توافق التخطيط والنص والخط. نجاح Workflow البنيوي وحده لا يغلق P01.1.

## 10. سجل ملفات المصدر وأدلتها

قيم SHA أدناه هي Git Blob IDs للنسخ التي فُحصت، وليست SHA-256 لمحتوى الملف.

| المسار | الصنف/الدوال | Git Blob SHA |
|---|---|---|
| `lib/core/database/quran_db_service.dart` | `QuranDbService`, `_getOrOpenDatabase`, `loadDynamicIndex`, `getAyahsBySurah/Page/Juz` | `a611745b9f87293f846a1e466341c154f60b3a98` |
| `lib/features/quran/models/quran_riwayah_model.dart` | `QuranRiwayah`, `allRiwayahs` | `699fa9a689e5f3a2659b7e6b7453796432f77607` |
| `lib/core/database/ayah_mapping_service.dart` | `_resolveEditionId`, `_validateMappingDatabase`, `getHafsAyahs` | `ba423423f9fe56a1142212bb963950467ab8bc4d` |
| `lib/core/database/supabase_other_storage_service.dart` | `bucketName`, `ensureLocalFile` | `5707bc9371af3c4ed14fa4e867a58630e22cbe2e` |
| `lib/features/quran/models/quran_page_layout_model.dart` | `QuranLayoutService`, `_loadPageSpecsUncached`, `_parsePageJson` | `f7ab5b36a72f2f5e20486c4504506d5ddf2ba25a` |
| `lib/features/quran/models/quran_reciter_model.dart` | `QuranReciter`, `QuranRecitersService.downloadSurah` | `2afaf363c2ebdf2778718a98eb57dc3916263570` |
| `lib/core/services/quran_ayah_timing.dart` | `AyahTimingItem`, `QuranAyahTiming` | `9e43417bb0a714b03aa4cd508de34eb1b31871d7` |
| `lib/core/database/tafsir_db_service.dart` | `TafsirDbService` | `95168eebd77af7ab39c9b2e889bfa0fe92c504fa` |
| `lib/core/database/quranpedia_tafsir_service.dart` | `QuranpediaTafsirService` | `7e9087221912a9d9852f4de2ef767e77dfb9f16d` |
| `lib/core/database/quranpedia_e3rab_service.dart` | `QuranpediaE3rabService` | `2704bb81adae24c2707a0be99f93dd1bee6ef3ea` |
| `lib/core/database/asbab_db_service.dart` | `AsbabDbService` | `6ff3536218ff4a94f3181b8916a55438dd6e6ad5` |
| `assets/data/reciters-index.json` | `/v1/reciters` and embedded license | `45f996fd5139a9dd212ab31cce3413035cd4b869` |
| `assets/data/uthmanic-hafs-v22-LICENSE.txt` | KFGQPC font license | `f6e9058b93cb4c142f3e9c4eae97438a778132d8` |


## 11. تدقيق قاعدة Mapping المضمّنة — 28 ديسمبر 2026

أضيف الملف الذي رفعه مالك المستودع من فرع `Other` إلى فرع التنفيذ في المسار المتوقع `assets/data/ayah_mapping.sqlite`، دون نقل ملفات أخرى من ذلك الفرع. Commit الإضافة: `6711e253d1ee7e11e4037f65286219325bbe1c0a`.

**بصمة الملف:** 311,296 bytes؛ SHA-256 `729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255`.

### 11.1 العقد والبنية

- `PRAGMA integrity_check = ok`، و`PRAGMA foreign_key_check = 0`.
- الجداول: `ayah_hafs_map` و`editions` و`metadata`.
- `ayah_hafs_map` يحتوي `edition_id, surah, ayah, hafs_ayah`، ومفتاحه الأساسي المركب هو الحقول الأربعة؛ وFK يربط `edition_id` بجدول `editions`.
- عدد الصفوف 25,116، وجميع قيم أعمدة الربط الأربعة غير NULL.
- لا توجد مجموعات ربط مكررة تماماً، ولا إحداثيات/معرّفات إصدار خارج النطاق 1–4، ولا أهداف `hafs_ayah` تشير إلى آيات غائبة عن `quran.sqlite`.
- Edition 1 (حفص) يطابق نفسه عددياً في كل صف؛ identity mismatches = 0.

### 11.2 كتالوج الروايات وتغطية Mapping العددية

| edition_id | edition_key | rawi | ayah_count في الكتالوج | source_ayahs الفريدة في Mapping | mapping rows |
|---:|---|---|---:|---:|---:|
| 1 | hafs-6236 | hafs | 6,236 | 6,236 | 6,236 |
| 2 | warsh-6214 | warsh | 6,214 | 6,214 | 6,294 |
| 3 | qalun-6214 | qalun | 6,214 | 6,214 | 6,294 |
| 4 | douri-6217 | douri | 6,217 | 6,217 | 6,292 |

كل إصدار يغطي 114 سورة، وكتالوج `editions` متطابق مع المعرفات والأسماء التي يستهلكها الكود الحالي: Hafs=1، Warsh=2، Qalun=3، Douri=4. جميع السجلات تعلن `reference=hafs-kufi`. لا توجد فروق بين `ayah_count` في الكتالوج وعدد مفاتيح الآيات المصدرية الفريدة في جدول Mapping.

يوجد 226 مفتاح آية مصدرية له أكثر من هدف حفص. هذا ليس فشلاً بنيوياً؛ metadata تصف ذلك بأنه multi-reference، والكود يرتب النتائج تصاعدياً ويعيد قائمة. يجب التحقق من صحة كل هذه المطابقات مقابل نصوص قواعد الروايات الأصلية قبل اعتمادها دلالياً.

### 11.3 طريقة البناء وأدلة المصدر المتاحة

جدول `metadata` يذكر:
- algorithm: `shared-letter-alignment`
- normalization: `arabic-letters-no-alef-hamza-v2`
- source_method: مطابقة نصوص آيات قواعد المشروع مع حفص، دون numeric offsets أو جداول Mapping خارجية.
- schema_version: `1`، ومرجع الأهداف `hafs-kufi`.

كما يوجد في فرع `Other` ملف `build_and_check.log` المرفوع مع قاعدة Mapping. يسجل بصمات SHA-256 لقواعد الإدخال المستخدمة في عملية البناء:
- Hafs: `8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc` — يطابق بصمة `assets/data/quran.sqlite` التي فحصها CI.
- Warsh: `665b6c5274b3b92a3db42750b031f73412c764725487a7afc77a5aecd37994d4`.
- Qalun: `1425607f7287cbfba3fb55c5182be20d4cc973d1d98f07e8c1959c7e49dda188`.
- Douri: `df332390de5bb659e8dad57db1ef4df29c5a185fadbbe9ddffe542a32c53bfdd`.

يسجل الملف أيضاً نجاح سكربت تحقق سابق واختباراً سلبياً متوقعاً لكسر حد آية Warsh. هذه سجلات مقدمة مع الملف وليست بديلاً عن إعادة تشغيل السكربتات على قواعد الإدخال الأصلية؛ ملفات قواعد Warsh/Qalun/Douri وسكربتات البناء والتحقق لم تُضم إلى فرع PR #15 في هذه المرحلة.

### 11.4 CI والاختبارات

أضيف `tool/ayah_mapping_audit.py` وتغطيته الاختبارية في `tool/tests/ayah_mapping_audit_test.py`، وحدث Workflow `.github/workflows/quran-data-audit.yml` لتشغيل تدقيق Mapping جنباً إلى جنب مع تدقيق الأصول السابق. يفحص التدقيق integrity/FK/schema/nulls، كتالوج الإصدارات، أعداد الآيات، تكرار الصفوف، الإحداثيات، أهداف حفص، وهوية Hafs، ويبلغ عن تعدد المراجع دون رفضه تلقائياً.

- Push run `52247586007` على commit `f55340747ba7c090d2f26a778c3d5830ea6724fc`: success.
- PR run `52247593806` على commit نفسه: success.
- Artifact PR: `quran-data-audit-32d65dfc2823cf8507e8f99877a1c71cb524c2d9`، ID `18029363619`.
- الاختبارات: 10 اختبارات ناجحة (6 لتدقيق الأصول و4 لتدقيق Mapping).

### 11.5 حدود الاستنتاج والقرار

هذه الفقرة تسجل حدود التدقيق الذي أُجري وقت إعداد هذا القسم، ولا تمثل شرطاً قائماً للتنفيذ بعد قرار مالك المستودع بتاريخ 28 ديسمبر 2026.

**قرار المالك:** قاعدة `assets/data/ayah_mapping.sqlite` معتمدة ومتحقق منها بالكامل من جهة المالك. لا تعاد مراجعتها ضمن الوحدات التالية، ولا تُطلب قواعد SQLite منفصلة لورش أو قالون أو الدوري. لا يُعد غياب قواعد الإدخال المنفصلة عائقاً أمام P01.2 أو الوحدات اللاحقة. هذا اعتماد نطاق موثق بتوجيه المالك، وليس ادعاءً بأن هذه الوحدة أعادت مطابقة النصوص مع قواعد خارجية.

**قرار التنفيذ:** إزالة fallback الرقمي الخطر من خدمة Mapping، واعتماد نتيجة typed fail-closed، مع استمرار الاعتماد على قاعدة Mapping الحالية كما هي. تفاصيل العقد في ADR `quran-p01-2-mapping-contract-adr-ar.md`.


## 12. تنفيذ P01.2 — عقد المطابقة الصارم

**الحالة:** تنفيذ P01.2 ونجاح تحليل Dart واختبارات العقد على Push وPull Request. يبقى اختبار Flutter widget/integration على جهاز فعلي غير مثبت.

### القرار المعماري

يسجل القرار المستقل في `quran-p01-2-mapping-contract-adr-ar.md`. أصبحت خدمة المطابقة تقدم `AyahMappingResult` بحالات منفصلة: `exactIdentity` و`mapped` و`noMapping` و`unsupportedRiwayah` و`databaseUnavailable` و`invalidMappingData` و`mappingVersionMismatch` و`invalidCoordinates`.

لا تُرجع الخدمة رقم الآية الخام عند غياب الصف أو تعذر فتح القاعدة أو ورود معرف غير مدعوم. لا يحمل إحداثيات قابلة للاستهلاك إلا `exactIdentity` أو `mapped`. قائمة أهداف حفص غير قابلة للتعديل، وتحافظ على جميع الأهداف المرتبة دون اختيار أول هدف. API التوافق القديم يرمي استثناءً typed بدلاً من fallback، ولا ينبغي إضافة مستهلكين جدد إليه.

### المستهلكون

تم تحويل الخدمات التالية إلى طلب نتيجة typed قبل تنفيذ استعلام المحتوى:
- تفسير السعدي: `TafsirDbService`.
- كتب Quranpedia للتفسير: `QuranpediaTafsirService`.
- كتب الإعراب: `QuranpediaE3rabService`.
- أسباب النزول: `AsbabDbService`.

تُمرر أخطاء Mapping typed إلى واجهة ملحقات الآية لتظهر رسالة تشرح تعذر إثبات المطابقة، منفصلة عن حالة عدم وجود مادة علمية. لا يُنفذ استعلام المحتوى عند أي حالة Mapping غير محلولة.

### التحقق البرمجي

- اختبارات النموذج تغطي الهوية، وتعدد الأهداف، وعدم قابلية تعديل القائمة، وغياب المطابقة، وحالات الفشل المنفصلة، ورفض استعمال حالة نجاح كحالة فشل.
- Workflow مستقل ينفذ فحص قابلية تحليل Dart، و`flutter analyze`، واختبار عقد Dart مباشر دون بناء Asset Bundle للتطبيق.
- نجح Push run `52252642852` وPR run `52252649806` على HEAD `62c57f98efa0d9ad1f27d82386f8fafc361cc9a5`؛ نجح التحليل دون ملاحظات، ونجحت اختبارات العقد.
- نجح تدقيق أصول القرآن العام run `52252642895`، بعد إزالة خطوة إعادة تدقيق Mapping من هذا الـworkflow احتراماً لقرار المالك. اختبارات أدوات التدقيق لا تعيد تدقيق ملف Mapping نفسه.
- محاولة `flutter test` توقفت قبل تشغيل الاختبارات بسبب Asset مفقود موجود مسبقاً ومشار إليه في `pubspec.yaml`: `assets/notes_editor/codemirror6/manifest.json`. لم تُنشأ ملفات بديلة ولم يتغير نطاق CodeMirror لمعالجة هذا العائق.
- لم يُنفذ اختبار Widget/Integration/E2E على جهاز فعلي؛ لذلك لا ندعي اكتمال التحقق السلوكي على الجهاز. لا يعيد هذا القيد فتح اعتماد Mapping أو يطلب قواعد روايات منفصلة.


## 13. تنفيذ P01.3 — التحقق البنيوي وتثبيت حزم الروايات

### القرار المعماري

تفاصيل القرار في quran-p01-3-riwayah-package-activation-adr-ar.md. لم يعد التطبيق يكتب قاعدة الرواية والخط مباشرة إلى مساريهما النهائيين أثناء التنزيل. ينزل كل مورد إلى staging باستخدام stream، ثم يفحص قاعدة SQLite والخط، ثم يحفظهما في generation directory غير قابل للتعديل باسم SHA-256 الكامل للملفين. لا يُحدّث active-package.json إلا بعد اكتمال الزوج والتحقق منه.

إيصال التثبيت يسجل معرف الرواية، أسماء الملفات، إصدار صيغة الإيصال والمدقق، بصمتي SHA-256 وحالة التوافق. قراءة الإيصال تتحقق من وجود الملفين وتطابق بصمتيهما. الملفات المسطحة القديمة لا تُحذف ولا تُعتمد تلقائياً دون إيصال.

### نطاق المدقق

**SQLite:**
- PRAGMA integrity_check وPRAGMA foreign_key_check.
- وجود جدول ayat وأعمدة المستهلك الخمسة.
- عدم فراغ البيانات، وأنواع صحيحة، وحدود سورة 1–114، وآية وصفحة موجبتين، وجزء 1–30.
- نص غير فارغ، ولا تكرار لإحداثيات (surah, ayah).

**SFNT/TTF:**
- التوقيع المدعوم، وحجم directory وحدود offsets/lengths.
- رفض table tags المكررة.
- اشتراط جداول cmap/head/hhea/hmtx/maxp/name وجداول glyph outline، وصحة unitsPerEm وعدد glyphs.

هذه فحوص سلامة بنيوية وليست مصادقة على المصدر أو الترخيص أو مطابقة الخط للنص.

### سلوك التنزيل والتفعيل

- التنزيل streaming مع مهلة 90 ثانية لكل مرحلة، وإلغاء عبر إغلاق HTTP client.
- لا يُستبدل الجيل النشط قبل التحقق من الملفين.
- خيار الإلغاء ظاهر في منتقي الروايات.
- التبديل لا يحفظ التفضيل إلا بعد تحميل قاعدة المرشح وفهرسها بنجاح.
- عند فشل التبديل يعاد تحميل الرواية السابقة ويظهر تنبيه للمستخدم.
- بدء التشغيل لا يفعّل حزمة خارجية دون attestation موثوق.

### القيد الحاسم

لم يثبت عقد المصادر الحالي وجود manifest أو Release ID أو checksums موثوقة تربط قاعدة كل رواية بخطها. لذلك إيصال التثبيت يصرح compatibility_status: not-verified، وتبقى الحزم الخارجية غير قابلة للتفعيل. لا يُسمح بتحويلها إلى verified استناداً إلى أسماء الملفات أو سلامة SQLite/SFNT وحدهما. يلزم إثبات مصدر موثوق يربط SHA-256 للملفين وإصدار الرواية.

### التحقق

اختبارات المدقق المستقلة تستخدم SQLite fixtures وSFNT fixtures مصطنعة، ولا تنفذ تنزيلات حية من Supabase ولا تثبت التوافق الطباعي على جهاز.

**نتائج CI على HEAD c82cf5fa5e797de2adc0f286a07a4b4f22b0e554:**
- Quran P01 data contracts — Push run 52257013238: success؛ جميع الخطوات مكتملة.
- Quran P01 data contracts — PR run 52257018909: success؛ جميع الخطوات مكتملة.
- Inspect bundled Quran data contracts — Push run 52257013199: success.
- Inspect bundled Quran data contracts — PR run 52257018865: success.
- flutter analyze: لا توجد ملاحظات في الملفات المستهدفة.
- اختبار AyahMappingResult واختبارات مدقق SQLite/SFNT المستقلة: ناجحة.

لم يجر تنزيل قواعد/خطوط Supabase الحية في CI، ولم يجر اختبار التفعيل أو الإلغاء على جهاز فعلي. لا تدعي هذه النتائج إثبات التوافق بين الخط وقاعدة النص.

---

## إفادة مالك المشروع بشأن اقتران الخط بالرواية — 28 ديسمبر 2026

أكد مالك المشروع أن كل رواية تستخدم الخط الموافق لها بنسبة 100%. سُجل ذلك كاعتماد مالك المشروع على مستوى كتالوج الروايات في ADR P01.3، ويُخزن في إيصالات الحزم الجديدة بالحالة `owner-attested`. هذا الاعتماد لا يُعرض كدليل ناشر مستقل أو توقيع release؛ وتبقى بصمات SHA-256 والفحوص البنيوية للقاعدة والخط شرطاً إلزامياً.

## عقد التخطيطات والعمل دون اتصال — P01.4

مصدر تخطيطات الصفحات مثبت على commit `b33eb9354f572e38d7440397ce7c1a24dc75605a` من مستودع `Create-layout-`. كل manifest يحدد الرواية وبصمة قاعدة SQLite المصدر. يرفض التطبيق التخطيط عند اختلاف البصمة، ويخزن الملفات محلياً ضمن جيل مستقل لكل رواية/قاعدة/commit. يتم التحقق من ملفات الصفحات بنيوياً ثم من حدود الكلمات مقابل آيات الصفحة في قاعدة SQLite النشطة.

التنزيل الكامل اختياري وصريح من إعدادات المصحف مع تقدم وإلغاء؛ أزيلت المزامنة الجماعية التلقائية من مسار تقليب الصفحات. عند عدم توفر تخطيط متوافق، يبقى العرض العامودي للنص متاحاً.

**استثناء Warsh:** manifest التخطيط يستخدم بصمة قاعدة `f04c53cacb75ae6689f02cc48da5a1a6c667a3d22e5222a4d5b9f2a72bce4b7e`، بينما سجل `build_and_check.log` السابق يسجل `665b6c5274b3b92a3db42750b031f73412c764725487a7afc77a5aecd37994d4`. لذلك لا يسمح التطبيق بعرض تخطيط Warsh إلا إذا طابقت القاعدة النشطة بصمة manifest حرفياً. لا تعني نتائج فحوص العقد أن موارد Supabase الحية أو تجربة الجهاز قد اختُبرت.


### فحص بيانات تقسيم المصدر (commit b33eb9354f572e38d7440397ce7c1a24dc75605a)

تحتوي شجرة المصدر على 604 ملفات صفحة JSON لكل رواية. لكن manifest يسجل أيضاً بيانات تقسيم DOC التالية:

| الرواية | raw_beginpage_count | raw_page_segments | split_missing_page_breaks | sqlite_page_field_used |
|---|---:|---:|---:|---|
| Hafs | 603 | 604 | 0 | true |
| Warsh | 602 | 603 | 1 | false |
| Qalun | 602 | 603 | 1 | false |
| Douri | 585 | 586 | 18 | false |

هذه قيم metadata لعملية توليد التخطيط وليست عدد ملفات JSON الموجودة؛ لا نستنتج منها أن ملفات الصفحات مفقودة. بدلاً من تجاهلها، يعتمد runtime على فحص حدود كل صفحة مقابل آيات الصفحة ورقم الصفحة في SQLite النشطة، ثم يتحقق من wordIndex ضمن كلمات الآية. أي حد يقع في صفحة أخرى أو يتجاوز كلمات الآية يرفض الصفحة ولا يعرض تخطيطاً غير متوافق.


## تحديث تحقق P01.1 — 29 ديسمبر 2026

هذا التحديث يضيف أدلة HEAD الحالي إلى جرد 27 ديسمبر، ولا يستبدل نتائج الفحص التاريخية:

- قاعدة Mapping المضمّنة: `assets/data/ayah_mapping.sqlite`، الحجم 311,296 بايت، SHA-256 الفعلي من CI: `729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255`.
- النسخة الموجودة في جذر المستودع `ayah_mapping.sqlite` والنسخة المضمّنة لها Git blob SHA واحد `f2cb206f60e0fea6de2d4e5b7fdc73b12390c642)، وبالتالي لا تمثلان قاعدتين مختلفتين.
- تدقيق Mapping الفعلي في Workflow `Quran data inventory and SQLite audit`، run `52579172809`، انتهى بنجاح. Artifact: [quran-data-audit](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52579172809/artifacts/18170245174).
- سجل التدقيق: `PRAGMA integrity_check = ok`، و0 foreign-key violations، و25,116 mapping rows، و0 duplicate exact groups، و0 invalid coordinates، و0 Hafs targets missing. كتالوج الإصدارات: Hafs 6236، Warsh 6214، Qalun 6214، Douri 6217. توجد 226 إحداثية مصدر لها أكثر من هدف حفص؛ وهذا مدعوم صراحة في metadata والعقد، ولا يرفضه المدقق.
- لا توجد في Git Tree الحالية ملفات `output/ayah_mapping/*.json` أو `build_and_check.log` أو `warsh_6214_rebuild.zip` أو قواعد SQLite الأربع المصدرية. لذلك لم أتحقق مستقلاً من سجل إعادة البناء أو من تغطية كل إحداثيات المصدر مقابل قواعد الروايات الأصلية الأربع.
- عُدّل مسار runtime في `AyahMappingService` ليقرأ Asset المضمّن ويضع نسخة محلية مُتحققاً منها قبل الفتح، بدلاً من الاعتماد على تنزيل Supabase عند أول استخدام. هذا يعالج اعتماد الشبكة في هذا المسار؛ قبول التشغيل النهائي مشروط باجتياز اختبار الخدمة في CI.
- لم تُغلق provenance/licensing لكل قواعد الروايات والتخطيطات ومصادر المحتوى العلمي. سلامة SQLite ووجود source metadata لا يثبتان حقوق إعادة التوزيع أو أصالة النص.

**حالة P01.1:** جرد الأصول وعقد Mapping المضمّن أصبحا أوضح ومؤتمتين، لكن الوحدة لا تُعد مغلقة نهائياً حتى تتوفر أدلة المصدر والترخيص المطلوبة، وتُراجع ملفات إعادة بناء Warsh الأصلية التي لم تظهر في الفرع.


### إعادة تشغيل التدقيق على HEAD الأحدث

أعيد تشغيل Workflow `Quran data inventory and SQLite audit` على HEAD `f1e5dcbddb9504228f5ddeb4a7960e89dc8edfa2` في run `52579532640`، وانتهى بنجاح. يشمل الـWorkflow الآن تشغيل `tool/ayah_mapping_audit.py` ورفع تقرير Mapping مع تقرير الأصول. لم تتغير بصمة قاعدة Mapping أو نتائجها الدلالية عن النتائج المسجلة أعلاه.


---

## نموذج موارد التشغيل والتدقيق المصدرّي النهائي — 30 ديسمبر 2026

يحل هذا القسم محل أوصاف التنفيذ التاريخية التي سجلت Mapping أو قاعدة Hafs أو خط Hafs كأصول runtime مضمنة.

- **Ayah Mapping:** Supabase `other/ayah_mapping.sqlite`, SHA-256 `729f5aba...`; تنزيل أول مرة إلى app-private DB directory، ثم cache مشترك لكل الروايات.
- **قواعد SQLite الأربع:** raw GitHub من commit `b46129ff162422fc162384755371dce7a8de91d1`، المسارات `input/{hafs,warsh,qalun,douri}/quran.sqlite`; كل ملف مرتبط ببصمة manifest.
- **الخطوط:** Hafs V22 من `fonts.quran.ws`; Warsh/Qalun/Douri من Supabase `mushafs`. تنزل مرة لكل رواية، وتتحقق SFNT وSHA المحلي.
- **التخطيطات:** من `output/{hafs,warsh,qalun,douri}` في commit نفسه، 604 صفحات لكل رواية؛ cache محلي بحسب الرواية وبصمة DB وcommit.
- **لا توجد نسخ Ayah Mapping أو Quran SQLite أو TTF للروايات الأربع في جذر المستودع أو Flutter assets.** بقيت ملفات البيانات غير المتعلقة بموارد المصحف حسب قائمة assets الصريحة.

### تدقيق تغطية Ayah Mapping

Workflow `Quran data inventory and SQLite audit` run `52694379261` أنهى بنجاح:
- 25,116 صف Mapping.
- Warsh 6,214 source ayahs؛ جميعها mapped؛ لا روابط زائدة.
- Qalun 6,214 source ayahs؛ جميعها mapped؛ لا روابط زائدة.
- Douri 6,217 source ayahs؛ جميعها mapped؛ لا روابط زائدة.
- 75 سجل `juz=0` (26 Warsh، 26 Qalun، 23 Douri) تمت تسويتها إلى Juz واحد مستنتج من أهداف Hafs؛ لا سجل غير محلول أو ملتبس.
- integrity check ناجح، 0 FK violations، 0 source coordinate duplicates.

### حالة التشغيل

تبديل الرواية يضمن Mapping المشترك، ثم قاعدة النص والخط للرواية، ثم manifest والصفحات الـ604. يعيد التطبيق استخدام الحزم المحلية. وعند إعادة تشغيل التطبيق، يستكمل تهيئة Mapping وحزمة تخطيطات الرواية المحفوظة إذا كان التنزيل غير مكتمل.

**حدود ما قبل الإنتاج:** اقتران الخط مع الرواية مسجل كتأكيد مالك المشروع وليس manifest موقعاً؛ تراخيص إعادة التوزيع لكل مصدر خارجي تحتاج مراجعة المنتج؛ واختبار E2E فعلي على Android/iOS لم يُجر بعد.


---

## تحديث نموذج موارد التشغيل بعد مراجعة HEAD `6e62320004815ae8d2d988cc719364d5bca275fb` — 30 ديسمبر 2026

هذا التحديث هو الوصف التنفيذي الحالي، ويصحح الملحق السابق §12 وما بعده حيث ذكر أن قاعدة حفص وخط حفص أزيلا من Flutter assets وأن الروايات الأربع كلها تُنزّل.

### موارد التطبيق الحالية

- **حفص:** قاعدة النص موجودة في `assets/data/quran.sqlite`، وخط V22 في `assets/data/uthmanic-hafs-v22.ttf`، والترخيص المرفق في `assets/data/uthmanic-hafs-v22-LICENSE.txt`. النموذج يعلن حفص `isDefaultAsset: true`، والخط معرف ضمن `pubspec.yaml`. ينسخ `QuranDbService` قاعدة حفص إلى مسار SQLite قابل للكتابة بعد مطابقة SHA وفحص عقد القاعدة.
- **Ayah Mapping:** ليست Flutter asset. المصدر Supabase Storage `other/ayah_mapping.sqlite` وبصمة SHA-256 `729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255`. قاعدة مشتركة تحفظ محلياً بعد التحقق ويعاد استخدامها.
- **Warsh/Qalun/Douri:** قواعد النص من commit `b46129ff162422fc162384755371dce7a8de91d1` في مستودع `Create-layout-`; والخطوط من Supabase Storage `mushafs`. تُنزّل كل حزمة خارجية وتتحقق قبل تفعيلها.
- **التخطيطات:** manifest وصفحات JSON من commit `b46129ff162422fc162384755371dce7a8de91d1`, وتُربط ببصمة قاعدة الرواية. التطبيق يجلب الصفحة المطلوبة ويستبق الصفحات المجاورة فقط؛ لا يبدأ تحميل جميع الصفحات الـ604 تلقائياً.

### بصمات التحقق

- قاعدة حفص المضمّنة: `8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc`.
- خط حفص المضمّن: `a6e59510dcaf3ec99db49427321a035ed94af555ffc7d27e7f430b5fd5e179f8`.
- Ayah Mapping: `729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255`.

نجح Workflow تدقيق المصدر [52706008382](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52706008382) في فحص قواعد النص المصدرية الأربع والخطوط ومطابقة Mapping. ونجح Workflow عقود P01 [52706008421](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52706008421) في فحص قاعدة حفص وخطها المضمّنين.

**حدود الاستنتاج:** وجود أصل حفص محلياً وفحص SHA لا يثبت وحده ترخيص قاعدة النص. ويظل تنزيل Mapping من Supabase منفصلاً عن أصول حفص المضمّنة. لا يُحذف هذا التحديث السجل التاريخي السابق، لكنه يحل محله عند وصف HEAD الحالي.
