# P09.5 — Export, Import, Backup, Read View: تقرير الإغلاق

**الحالة:** مكتملة على مستوى خدمات النقل والقراءة والمراجعات والاختبارات الآلية.  
**الفرع:** `research/codemirror6-integration-architecture-20261219` — **PR #13**  
**SHA المصدر الذي اجتاز CI:** `e5acfd74b5d43f50c2ad58371caf85d09d2403d3`

## الثوابت

- `note_pages.content_md` هو المصدر الدائم الوحيد لمحتوى Markdown.
- Export لا يصدر DOM أو HTML أو AST أو Decorations، ولا يضيف frontmatter/Metadata إلى Markdown الخام.
- Import يحافظ على المصدر، ويغيّر فقط attachment destination عند إعادة ربط ID لمرفق مستورد جديد.
- Bundle backup/import يمر عبر `NoteTransferService`؛ لم يظهر في شجرة Notes كيان إنتاج مستقل باسم `NoteBackupService`، لذلك لم تُنشأ خدمة موازية.
- `NoteMarkdownView` يبقى عارض AST للـPreview/Embeds والمراجعات، و`NoteReadingView` يبقى قارئ نموذج القراءة القائم. لا يُحذف أي منهما بسبب انتقال المحرر.
- Revision history يخزن `content_md` لا AST أو Quill blocks.

## مسارات التنفيذ

### Export / Import

- `NoteExportService.toMarkdown` يصدر body كما هو دون Metadata.
- `NoteTransferService.exportMarkdown/importMarkdown` ينفذان نقل ملف Markdown.
- `NoteTransferService.exportBundle/importBundle` ينفذان bundle محمولاً مع manifest والتحقق من ZIP expansion والأحجام والمسارات والبصمات، والتحقق من attachment/cover payloads، والـrollback عند فشل إنشاء الصفحة، وإعادة ربط attachment IDs.
- الروابط الخارجية تبقى روابط؛ لا يحدث تنزيل تلقائي للملفات البعيدة.
- المرفق غير الموجود لا يؤدي إلى حذف URI من Markdown.

### Read View

- `NoteMarkdownView` يعرض AST Markdown في Preview/Embeds، مع placeholders آمنة للصور/HTML غير الموثوق، callbacks للروابط والمرفقات، وFlutter renderers لـMath وMermaid.
- `NoteReadingView` ما زال قارئاً مستقلاً لنموذج القراءة القائم؛ لا نفترض أنه بديل عن `NoteMarkdownView` أو العكس.
- تغطية العرض الحالية موزعة على اختبارات renderer المتخصصة؛ اختبار round-trip لا يدّعي أنه شغّل كل Renderer داخل Widget واحد.

### Revision / Restore

- `NoteRevision.contentMd` وعمود `note_revisions.content_md` يحفظان Snapshot Markdown الخام.
- `NotesRepository.restorePageRevision` ينفذ restore ذرياً مع expected content version.
- `NoteMarkdownEditorScreen` يزامن الاستعادة مع مستند CodeMirror عبر Replace Document/compare-and-swap ثم المرآة والحفظ.
- Metadata مثل title/summary لا تستبدل بمحتوى Revision.

## أدلة الاختبار

| المسار | ما يثبته |
|---|---|
| `test/features/notes/p09_export_import_read_parity_test.dart` | Fixture مشتركة مع SQLite وfilesystem؛ exact Markdown export، Bundle export/import، checksum وbytes للمرفق، ID rebinding، ثبات أنواع AST والمراجع والمهام وSource Ranges |
| `test/features/notes/note_export_service_test.dart` | اختباران للتصدير الحرفي واسم ملف آمن |
| `test/features/notes/note_transfer_service_test.dart` | 12 اختباراً لـMarkdown/bundle round-trip، metadata، attachment rebinding، ZIP expansion، path traversal، missing payloads، checksum، rollback، remote links وmalformed UTF-8 |
| `test/features/notes/markdown/note_markdown_view_test.dart` | عارض AST، inert HTML/remote images، RTL/LTR، self-embed cycle، link dispatch، callout/toggle، Math/Mermaid callbacks، reserved references، attachment resolver callbacks |
| `test/features/notes/widgets/note_reading_view_test.dart` | 10 اختبارات للقراءة: text/headings/tables/callouts، marks، read-only preview، footnotes، comments، unavailable media، direction، Math |
| `test/features/notes/widgets/note_table_reading_parity_test.dart` | اختباران لـheaderless tables وRTL/header styling parity |
| `test/features/notes/note_revision_test.dart` | exact Markdown snapshots، عدم وجود blocks_json/attachments_json، restore ذري، metadata ثابتة، وقراءة بعد reopen |
| `test/features/notes/note_markdown_editor_screen_test.dart` | revision preview/restore على CodeMirror مع compare-and-swap والتعامل مع CAS conflict |

## Fixture المشتركة

`test/fixtures/notes/p09_service_parity.md` تحتوي inline marks، tasks، callout، GFM table، Note/Embed، attachment links/images، Quran/Schedule/Project references، tag/anchor، footnote، Math وMermaid. يستخدم اختبار round-trip هذه Fixture مع SQLite/filesystem؛ أما اختبارات القراءة فتتحقق من عقود العارض كلٌ في نطاقه، دون إنشاء Widget harness تجميعي يتجاوز حدود الاختبارات المتخصصة.

## التحقق

على SHA `e5acfd74b5d43f50c2ad58371caf85d09d2403d3`:
- Notes consolidated validation — run **51960490367**: **788 اختباراً ناجحاً** مع نجاح Flutter analysis.
- CodeMirror 6 validation — run **51960490423**: **246 اختباراً ناجحاً**.
- Android build — run **51960490358**: **Success**؛ بوابة Flutter، ARM32 Release، TextField baseline، Renderer lifecycle QA، Feature-Flag QA وP07 SQLite/autosave QA artifacts اكتملت ورفعت.

## حدود الإغلاق

- لا تغيير في production services أو SQLite schema مطلوب لهذا الإغلاق.
- لا تحويل لـDOM/AST إلى مصدر تخزين، ولا حذف لـQuill أو NoteMarkdownEngine أو AST أو NoteMarkdownView أو NoteReadingView.
- TextField يظل مسار الرجوع؛ Quill ليس مسار الرجوع.
- لا يدّعي التقرير تكافؤاً بصرياً على كل جهاز فعلي؛ يثبت عقود الخدمات والاختبارات الآلية المذكورة.
