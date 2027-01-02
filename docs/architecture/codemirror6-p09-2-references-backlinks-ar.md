# P09.2 — تدقيق وإغلاق References and Backlinks

**الحالة:** COMPLETE  
**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** #13 — Open / Draft  
**رأس كود التنفيذ الذي اجتاز الاختبارات:** `5852955322b9616a27386610e3da0aea05380bdc`

## القرار المعماري

تبقى `note_pages.content_md` هي المصدر المرجعي الوحيد للمحتوى. مراجع Markdown وBacklinks إسقاط مشتق قابل لإعادة البناء، وليست بيانات أصلية ولا يتم تحريرها مستقلاً عن المصدر.

- `NoteMarkdownEngine` في Dart يستخرج المراجع الدلالية من Markdown المعتمد.
- `NoteReferenceIndex` يعيد بناء `note_markdown_references` ويربط كل إسقاط بـ`source_content_version`.
- `note_index_state` يحدد ما إذا كان إسقاط المراجع حديثاً بالنسبة إلى نسخة المصدر.
- يتم التحليل خارج معاملة الاستبدال، ثم يعاد فحص `content_version` داخل المعاملة قبل استبدال الصفوف؛ النتيجة القديمة لا يمكنها الكتابة فوق نسخة أحدث.
- الاستبدال والحالة `indexed` يُحفظان ذرياً. عند الفشل يبقى الفهرس `pending` ويظل Markdown الأصلي دون تغيير.
- Lezer مسؤول عن Syntax Tree للمحرر فقط؛ لا يصادق على مرجع Observant ولا يحل محل محلل Dart.
- لا تغيير في SQLite schema أو `content_md` أو ملكية النص الحي داخل CodeMirror.

## دورة حياة الفهرس

1. عند إنشاء الصفحة أو حفظ Markdown، يعاد بناء فهرس الصفحة من المحتوى المحفوظ.
2. عند تغيّر العنوان أو aliases أو حالة الصفحة/القسم، تُعلّم الإسقاطات المتأثرة أو جميع الإسقاطات اللازمة بأنها `pending`.
3. مسار الصيانة يعيد بناء الإسقاطات المعلقة؛ كما تدعم الخدمة إعادة بناء صفحة واحدة أو جميع الصفحات.
4. لا تعرض استعلامات الروابط أو Backlinks صفوفاً لا تطابق حالة `indexed` ونسخة المصدر الحالية.
5. إعادة البناء متكررة بأمان ولا تكتب في Markdown ولا تزيد `content_version`.

## أنواع المراجع ودلالات الحالة

| النوع | تمثيله في الإسقاط | قرار المعالجة |
|---|---|---|
| Note / Note Embed | `obsidian_page` | حلّ إلى معرّف صفحة ثابت؛ حالة الهدف/المرساة محسوبة من قاعدة البيانات والمحتوى |
| Legacy Wiki Link | `obsidian_page` عند حل فريد، وإلا `legacy_wiki_link` | لا اختيار عشوائياً عند غموض العنوان أو alias |
| Quran Ayah | `quran_ayah` | التحقق من صيغة المعرّف وحدود surah الأساسية في Dart |
| Dhikr | `dhikr` | التحقق من فك المعرّف الثابت في Dart |
| Schedule Task | `schedule_task` | التحقق من بنية المعرّف في Dart |
| Project | `project` | `reserved`؛ لا يوجد هنا resolver دلالي يثبت وجود كيان Project |
| Attachment | `attachment` | يبقى `unresolved` في فهرس المراجع؛ الملكية والملف والمسار مسؤولية Attachment Resolver |
| Anchor | `anchor` / `anchor_definition` | تعريفات الكتل منفصلة عن الروابط؛ الروابط المحلية تُحل إلى المصدر |
| Tag | `obsidian_tag` | تطبيع المعرّف وتخزينه كمرجع مشتق |
| External Link | `external_link` | قبول HTTP(S)/mailto الآمن وفق قواعد Dart |
| Invalid | `invalid` | صف خامل لا يتحول إلى رابط قابل للتنقل |

**حدود مهمة:** حالة `valid` لأنواع Quran/Dhikr/Schedule تعني أن صيغة المرجع ومعرّفه اجتازا التحقق الموجود في Dart؛ لا تدّعي هذه الحالة أن خدمة المجال تحققت من وجود السجل الفعلي في كل مصدر بيانات. وProject يبقى `reserved`، والمرفق لا يصبح صالحاً لمجرد وجود URI. هذا الفصل يمنع الخلط بين صحة الصيغة ووجود الهدف وملكيته.

## Backlinks

- تُستخرج من الإسقاط الحالي فقط، وتقتصر على المراجع المحلولة إلى صفحة نشطة.
- تشمل Note Embeds باعتبارها علاقة إلى الصفحة نفسها.
- تستخدم `DISTINCT` حتى لا يتكرر المصدر في قائمة Backlinks بسبب تعدد الروابط أو وجود Embed.
- تستبعد الروابط المكسورة والعناوين الملتبسة والأهداف/المصادر المؤرشفة أو المحذوفة أو التابعة لقسم مؤرشف.
- الروابط التي تشير إلى Anchor غير موجود لا تُحوّل إلى هدف عشوائي؛ حالة `unresolved_anchor` تبقى ظاهرة كمرجع إلى الصفحة، ولا تدّعي وجود المرساة.

## اختبارات القبول

ملف `test/features/notes/note_reference_index_test.dart` يحتوي 8 حالات اختبار تغطي:
- استخراج المراجع الداخلية وEmbeds والروابط الخارجية والأنواع المخصصة.
- Note IDs وAnchors، المراجع المكسورة، Tags، والتعريفات المحلية.
- حل Wiki Links بالعنوان/alias وإبطالها عند تغيير alias.
- إبقاء الروابط المفقودة Broken دون تعديل Markdown.
- إعادة بناء idempotent وعدم تغيير النص أو نسخة المحتوى.
- رفض Snapshot قديم إذا تغيرت نسخة المصدر قبل Commit.
- Backlinks المميزة مع تكرار الروابط والـEmbeds، وتحديثها عند أرشفة الهدف واستعادته.
- عدم إنشاء Backlinks عشوائية عند غموض Wiki Link.

كما يحتوي `test/features/notes/note_link_reference_codec_test.dart` على 5 اختبارات لمعرّفات Quran وDhikr، بما فيها round-trip والرفض الآمن للمعرّفات غير الصالحة.

## نتائج CI على كود التنفيذ

- Notes consolidated validation — run [51916672520](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51916672520): formatting gates المحددة، تحليل Flutter الكامل، P02.3 fixtures، ثم **776 اختبار Flutter ناجحاً**.
- CodeMirror validation — run [51916672521](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51916672521): بناء الحزمة والتحقق منها، اختبارات RTL/LTR والبروتوكول، تحليل Dart واختبارات Host/Bridge/Lifecycle ناجحة.
- Android APK — run [51916672896](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51916672896) على SHA التنفيذ، وrun [51917028533](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/51917028533) على HEAD الوثائقي النهائي: **Success** لكليهما. اكتمل ARM32 Release وبناء QA APKs لـP02.3 وP03.3 وP05.4 وP07، ورُفعت الـArtifacts إلى GitHub.

## التغييرات وحدودها

- تغيير الإنتاج: لا شيء. التدقيق أثبت أن NoteReferenceIndex وRepository وSchema الحاليين يحققون العقد المطلوب، ولم تظهر فجوة تستدعي تعديل منطق الإنتاج.
- التغيير البرمجي في هذه الوحدة: اختباران تكامليان إضافيان في `note_reference_index_test.dart` لتثبيت سلوك Backlinks في دورة حياة الأهداف ومنع الربط الاعتباطي للـWiki Links الملتبسة.
- لا حذف أو نقل ملكية لـ`NoteMarkdownEngine` أو AST أو `NoteReferenceIndex` أو خدمات Dart.
- لا تعديل على مخطط SQLite أو تنسيق Markdown أو المسار الحي لكل حرف.

**قرار الإغلاق:** P09.2 مكتملة على مستوى تنفيذ References/Backlinks والاختبارات الآلية. لا يعني ذلك أن Project أصبح قابلاً للحل، أو أن مراجع المرفقات تحققت من الملكية داخل هذا الفهرس، أو أن Lezer حل محل دلالات Observant.
