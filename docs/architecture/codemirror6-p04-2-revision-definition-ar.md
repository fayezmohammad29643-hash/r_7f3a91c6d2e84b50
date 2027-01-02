# P04.2 — تعريف Revision المستند داخل Session

**الحالة:** أضيف عقد Revision ودلالاته واختباراته المشتركة. لم يتم تحويل WebView الإنتاجي من Protocol v1 إلى Protocol v2 في هذه الوحدة؛ ربطه بالـBridge والمرآة يتم في وحدات P04 اللاحقة.

## 1. التعريف المعتمد

`revision` عدّاد حالة النص داخل جلسة تحرير واحدة (`documentId` + `sessionId`). يبدأ المستند عند فتح Session جديدة من `0`، ويزداد بمقدار واحد لكل ChangeBatch مقبولة تمثل معاملة مستند كاملة.

هذا العداد مؤقت داخل الجلسة؛ لا يُحفظ في SQLite ولا يستخدم كرقم إصدار دائم.

هناك أربعة أرقام مستقلة:

| الحقل | المالك والنطاق | متى يتغير |
|---|---|---|
| `sequence` | ترتيب رسائل JavaScript → Dart داخل جيل صفحة المحرر | مع الرسائل الصادرة من المحرر؛ مستقل عن تغيّر النص |
| `revision` | حالة النص داخل Session واحدة | مرة واحدة لكل ChangeBatch مقبولة |
| `note_pages.content_version` | Repository/SQLite؛ رمز التفاؤل لمنع الكتابة فوق نسخة دائمة أحدث | بعد نجاح حفظ محتوى مختلف داخل معاملة SQLite |
| `note_revisions.revision_number` | سجل اللقطات التاريخية الدائم | عند إنشاء نقطة تاريخية جديدة |

قد يكون `content_version = 27` عند فتح Session جديدة بينما `revision = 0`. وقد يصل `revision` إلى 80 قبل أول حفظ تلقائي ناجح، بينما يظل `content_version` دون تغيير.

## 2. قاعدة ChangeBatch

كل ChangeBatch تمثل انتقالاً واحداً فقط:

`revision == baseRevision + 1`

يجب أن يكون `baseRevision` هو Revision التي بُنيت عليها جميع Changes في الدفعة. يجوز أن تحتوي الدفعة على عدة تغييرات موضعية، لكنها تظل معاملة تحرير واحدة وليست سلسلة انتقالات داخلية.

- `batchId` مفتاح منع تكرار للدفعة.
- `sequence` ترتيب نقل الرسائل في جيل الصفحة.
- لا يصدر Revision جديد من Selection أو Theme أو Heartbeat أو Snapshot أو مجرد وصول رسالة.

## 3. قواعد القبول والرفض

| الحالة | الشرط | القرار | تغيير Revision |
|---|---|---|---|
| دفعة متصلة | `baseRevision == currentRevision` و`revision == currentRevision + 1` | مؤهلة للقبول | بعد تطبيق المعاملة كاملة فقط |
| تكرار معروف | `batchId` سبق قبوله بنفس زوج Base/Revision | `duplicate` | لا تغيير |
| دفعة قديمة | `baseRevision < currentRevision` وBatch ID غير معروف في سجل التكرار | `stale` | لا تغيير |
| فجوة مستقبلية | `baseRevision > currentRevision` | `gap` | لا تغيير؛ تحتاج مصالحة لاحقاً |
| انتقال غير متصل | `revision != baseRevision + 1` | `invalid` | لا تغيير |
| إعادة استخدام Batch ID | Batch ID معروف مع زوج Base/Revision مختلف | `batchIdReused` | لا تغيير |
| بيانات غير صالحة | Revision سالبة/غير آمنة، Batch ID فارغ/خارج الحد، أو تجاوز المجال | `invalid` | لا تغيير |

`inspectChangeBatch` لا يغير الحالة. `commitChangeBatch` يحدّث العداد فقط بعد أن ينجح المستهلك في تطبيق جميع Changes والتحقق منها كوحدة واحدة. يجب ألا يستدعي المستهلك Commit بعد تطبيق جزء من الدفعة.

تحتفظ آلية الكشف عن Batch IDs بآخر 256 معرفاً افتراضياً بحد أقصى مضبوط. بعد خروج معرف قديم من الذاكرة، تظل رسالته غير قابلة للتطبيق لأن `baseRevision` أصبح أقدم من الحالة الحالية؛ قد تُصنّف حينها `stale` بدلاً من `duplicate`، لكنها لا تعيد تطبيق النص.

## 4. Snapshot وتهيئة الجلسة والأوامر

- `initialize.payload.revision` يحدد Revision التي يمثلها نص البداية.
- `initialized.payload.revision` يؤكد أن CodeMirror بدأ من Revision نفسها؛ لا ينشئ Revision جديدة.
- `snapshotResponse.payload.revision` يصف نسخة النص التي تحملها Snapshot، ولا يرفع Revision لمجرد وصولها.
- `selectionChanged.payload.revision` يحدد نسخة النص التي تنتمي إليها مواضع Selection.
- `heartbeat.payload.revision` تقرير عن النسخة الحالية، وليس انتقالاً.
- `replaceDocument.payload.expectedRevision` شرط تفاؤلي: إذا لم تطابق Revision الحالية يرفض الأمر دون تعديل. عند تنفيذ الاستبدال فعلياً يصدر المحرر ChangeBatch واحدة إذا تغير النص، وبذلك يحصل الانتقال بالطريقة نفسها.
- إعادة إنشاء WebView لنفس Session تستعيد آخر Revision مقبولة. فتح Session جديدة يبدأ من الصفر حتى لو كان `content_version` للصفحة أكبر من واحد.

قبول Snapshot متأخرة أو مطابقة طلبها، وتنسيق دفعات وصلت أثناء Snapshot، يبقى ضمن P04.5. طلب Snapshot عند فجوة Revision يبقى ضمن P04.7 والتنسيق مع P04.4.

## 5. حدود التنفيذ في هذه الوحدة

تمت إضافة:

- `note_editor_revision.dart`: Revision Ledger مستقلة عن Repository، مع تصنيف الانتقالات والقبول والرفض ومنع التكرار.
- `revision_v2.js`: تنفيذ JavaScript مطابق للقرارات نفسها.
- اختبارات Dart وNode تقرأ سيناريوهات Revision مشتركة من `fixtures.json`.
- تحقق Runtime في مدققي Protocol v2 من شرط الانتقال الأحادي `revision == baseRevision + 1`.
- وصف JSON Schema صريح للشرط، مع الإقرار أن علاقة المقارنة العددية تُفرض بواسطة مدققات Runtime.

لم تتغير:

- `NotesSchema` أو مخطط SQLite.
- `NotesRepository.saveMarkdownContent` أو optimistic `content_version` update.
- `note_pages.content_md` أو `content_version`.
- بروتوكول WebView الإنتاجي P03، ولا مسار TextField الاحتياطي.
- آلية Document Mirror أو UTF-16 application (P04.3/P04.4)، أو Snapshot/Queue/Resync.

## 6. أدلة التنفيذ

- `lib/features/notes/editor/bridge/note_editor_protocol.dart`
- `lib/features/notes/editor/bridge/note_editor_revision.dart`
- `tool/codemirror6_spike/src/protocol_v2.js`
- `tool/codemirror6_spike/src/revision_v2.js`
- `tool/codemirror6_spike/protocol/v2/schema.json`
- `tool/codemirror6_spike/protocol/v2/fixtures.json`
- `test/features/notes/editor/codemirror6_protocol_v2_test.dart`
- `test/features/notes/editor/codemirror6_revision_v2_test.dart`
- `tool/codemirror6_spike/src/protocol_v2.test.js`
- `tool/codemirror6_spike/src/revision_v2.test.js`

## 7. بوابة القبول

تُقبل P04.2 عندما تنجح اختبارات مشتركة تثبت: خطوة Revision واحدة فقط لكل دفعة، وعدم ترقية العداد أثناء الفحص، وقبول الدفعات المتصلة، ورفض المكررة والقديمة والمستقبلية وإعادة استخدام Batch ID والانتقالات غير الصالحة، مع نجاح تنسيق Dart والتحليل وCI. لا تعني هذه الوحدة وحدها أن Protocol v2 صار موصولاً بالـWebView الإنتاجية أو أن P04.3–P04.7 منفذة.
