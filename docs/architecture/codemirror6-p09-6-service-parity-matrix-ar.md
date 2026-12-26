# P09.6 — مصفوفة تكافؤ خدمات Observant

**الفرع:** `research/codemirror6-integration-architecture-20261219`  
**PR:** [#13](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/pull/13)  
**SHA التنفيذ الذي اجتاز CI:** `92a5d16ceebac8fb254421f1ff3f0abc78902875`  
**الحالة:** COMPLETE — المصفوفة موثقة ومربوطة بمستهلكي الإنتاج واختباراتها، والتحقق النهائي على SHA `92a5d16ceebac8fb254421f1ff3f0abc78902875` ناجح.

## 1. حدود الملكية

| الطبقة | المالك | ما لا تملكه |
|---|---|---|
| النص الحي أثناء التحرير | CodeMirror `EditorState` | لا يملك SQLite أو الملفات أو فهرس المراجع |
| شجرة Syntax للمحرر | Lezer داخل CodeMirror | لا تحل دلالات Observant ولا تستبدل AST خدمات Dart |
| المرآة والجلسة والخدمات | Flutter/Dart عبر `NoteEditorHost` وRepository | لا تصبح المرآة مصدراً دائماً لمجرد قبول التعديل |
| المصدر الدائم | SQLite `note_pages.content_md` | لا DOM ولا HTML ولا AST ولا Decorations |
| المرفقات | Dart `NotesRepository` و`NoteFileStore` | لا مسارات ملفات أو صلاحيات عامة في JavaScript |

لا يوجد Parser ثالث. `NoteMarkdownEngine` وAST يظلان لخدمات Dart والقراءة والنقل والتنظيف التي تحتاج تحليلاً دلالياً؛ ولا يعملان على كل ضغطة مفتاح في مسار CodeMirror.

## 2. مصفوفة الخدمة × المستهلك × عقد المحرر × الاختبار

| الخدمة / السلوك | المصدر والمالك | مستهلكو الإنتاج | عقد التكامل مع CodeMirror | اختبارات الإثبات |
|---|---|---|---|---|
| Markdown parsing وAST الدلالي | `NoteMarkdownEngine` و`NoteMarkdownDocument` في Dart؛ المصدر `content_md` | `NoteMarkdownEditorScreen` للـPreview/Anchor/Revision Preview؛ `NoteReferenceIndex`؛ `NoteTransferService`؛ عمليات قوالب `NotesRepository`؛ `NoteAttachmentCleanupService`؛ `NoteReadingView` و`NoteMarkdownView` | تحليل Snapshot/محتوى محفوظ أو عند طلب القراءة والخدمة؛ ليس callback لكل حرف؛ لا يُرسل AST إلى WebView | `note_markdown_engine_test.dart`، `note_markdown_engine_regression_test.dart`، `note_markdown_view_test.dart`، `note_markdown_editor_screen_test.dart`، `note_attachment_cleanup_test.dart` |
| References وBacklinks | `NoteReferenceIndex` وإسقاط `note_markdown_references`؛ `source_content_version` يربط الإسقاط بالمصدر | `NotesRepository` وواجهات فتح الروابط/قائمة Backlinks | Dart يصادق على النوع والهدف والملكية؛ لا يقرر Lezer صحة مراجع Observant؛ نتائج قديمة لا تُطبق على Revision أحدث | `note_reference_index_test.dart`، `note_link_reference_codec_test.dart` |
| Search وFTS | `NotesSearchIndex`/FTS5 إسقاط مشتق من `content_md` وبيانات الصفحة | `NotesRepository.searchPageEntries` و`NotesExploreScreen` | النتيجة تحمل UTF-16 Source Range و`sourceContentVersion`؛ يعاد جلب الصفحة ويعاد حساب النطاق عند تغير النسخة؛ Host يتحقق قبل `goToSourceRange` | `note_search_fallback_test.dart`، `notes_search_index_batch_test.dart`، `notes_search_index_retry_test.dart`، اختبارات ترحيل FTS v12/v13 |
| Attachments وResolver | صف `note_attachments` و`NoteFileStore` و`NoteAttachmentResolver` في Dart | `NoteMarkdownEditorScreen` و`WebViewNoteEditorHost` عبر descriptor محدود | الطلب يحمل attachment ID opaque وrequestId/revision؛ Dart يتحقق من الصفحة والملكية والحالة والمسار والملف؛ الرد لا يحمل file path أو file:// أو native capability؛ الفشل Placeholder ولا يمحو Markdown | `note_attachment_resolver_test.dart`، `note_editor_attachment_descriptor_test.dart`، `note_media_storage_integration_test.dart`، `note_markdown_editor_screen_test.dart`، `attachment_bridge.test.js` |
| Markdown Export | `NotePage.contentMd`؛ `NoteExportService` | واجهات تصدير الملاحظات | تصدير النص الخام كما هو؛ لا إضافة Metadata ولا تصدير DOM/AST | `note_export_service_test.dart`، `note_transfer_service_test.dart`، `p09_export_import_read_parity_test.dart` |
| Markdown Import | `NoteTransferService.importMarkdown` ثم `NotesRepository` | مسار استيراد ملفات Markdown | الاحتفاظ بالمصدر الحرفي؛ مراجع المرفقات بلا ملفات تبقى محفوظة مع تحذير؛ لا تنزيل تلقائي للروابط الخارجية | `note_transfer_service_test.dart`، `p09_export_import_read_parity_test.dart` |
| Bundle / Backup Export-Import | `NoteTransferService.exportBundle/importBundle` وملفات الصفحة المملوكة | واجهات النقل/النسخ الاحتياطي للملاحظات | manifest محدود، فحص ZIP والمسارات والأحجام والبصمات، نقل المرفقات والغلاف، وإعادة ربط Attachment IDs عند الاستيراد | `note_transfer_service_test.dart`، `p09_export_import_read_parity_test.dart` |
| Read View وPreview | `NoteMarkdownView` لعرض AST Markdown؛ `NoteReadingView` لعرض نموذج القراءة القائم | Preview والمراجعات وNote Embeds وواجهات القراءة | عرض للقراءة فقط؛ لا يكتب إلى المصدر؛ HTML غير الموثوق inert؛ Math/Mermaid يمران عبر Flutter renderers؛ الروابط والمرفقات عبر callbacks محددة | `test/features/notes/markdown/note_markdown_view_test.dart`، `test/features/notes/widgets/note_reading_view_test.dart`، `test/features/notes/widgets/note_table_reading_parity_test.dart` |
| Revision History / Restore | `note_revisions.content_md` و`NoteRevision` | `NoteMarkdownEditorScreen` لمعاينة Revision واستعادتها | استعادة عبر Replace Document/expectedRevision ثم Mirror وAutosave/Repository؛ لا تخزين AST أو Quill blocks في سجل المراجعات | `note_revision_test.dart`، `note_markdown_editor_screen_test.dart`، `codemirror6_revision_v2_test.dart` |
| Clipboard Import | `NoteClipboardImportParser` في Dart | مسار Paste/Import في شاشة المحرر | تحويل النص/HTML/CSV/TSV إلى محتوى منظم آمن قبل إدخاله؛ لا Native file access من JavaScript | `note_clipboard_import_parser_test.dart`، `note_markdown_editor_screen_test.dart` |
| Attachment Cleanup | `NoteAttachmentCleanupService`؛ Markdown الحالي والمراجعات المحتفظ بها هما مدخلات تحديد الاستخدام | Repository lifecycle وعمليات الحذف/التنظيف | لا حذف لملف ما زال مشاراً إليه في المصدر أو Revision؛ إعادة التفعيل/التنظيف من Dart فقط | `note_attachment_cleanup_test.dart` |
| Legacy structured-block compatibility | `NoteMarkdownDocumentCodec` و`NoteExportService.toMarkdownContent` كطبقة توافق | مسارات توافق البيانات القديمة التي ما زال لها مستهلك | ليس مسار تحرير CodeMirror ولا مصدر التخزين؛ لا يُحذف لمجرد انتقال المحرر | اختبارات codec/export ذات الصلة وجرد P09.1 في `codemirror6-p09-1-engine-consumer-audit-ar.md` |

## 3. نتائج تدقيق المستهلكين وحدود الاستنتاج

1. تدقيق P09.1 قرأ كل ملفات Dart الـ248 في `lib/` و`test/` عند SHA `f33d2d22780643d5ee8e8b7ae6dfc7dd071926f9`، وحدد مستهلكي المحرك وAST والعارض، بما في ذلك `NoteAttachmentCleanupService`.
2. تقارير P09.2 وP09.3 تثبت أن المراجع والبحث إسقاطات Dart/SQLite مشتقة من Markdown وليست جزءاً من شجرة المحرر.
3. P09.4 يثبت حد المرفقات عبر Resolver وDescriptor وجسر ذي رسائل محددة؛ لا يمرر مساراً محلياً أو صلاحية عامة إلى JavaScript.
4. P09.5 يستخدم Fixture مشتركة في اختبار SQLite/filesystem round-trip، بينما تختبر مجموعات NoteMarkdownView وNoteReadingView عقود العرض كلٌ على حدة؛ نجاحها لا يعني أن CodeMirror أصبح المحرر الافتراضي.
5. لا يوجد ملف خدمة مستقل باسم `NoteBackupService` في شجرة Notes الحالية؛ عملية bundle backup/import موكلة إلى `NoteTransferService`. لا تُنشأ خدمة موازية لمجرد تسمية المخرج في الخطة.
6. لا تحذف `NoteMarkdownEngine` أو AST أو `NoteMarkdownView` أو `NoteReadingView` أو Quill/codec قبل جرد جميع المستهلكين وإثبات بديل لكل واحد. TextField يظل مسار الرجوع.

## 4. معايير إغلاق P09.6

- [x] تسجيل مالك كل خدمة ومصدر بياناتها الدائم.
- [x] ربط مستهلكي الإنتاج بحدود CodeMirror/Host/Dart.
- [x] ربط كل خدمة باختبارات موجودة بأسمائها ومساراتها.
- [x] توثيق نطاقات المصدر وإصدارات المحتوى حيث تنطبق.
- [x] توثيق حد المرفقات وغياب مسارات الملفات من Bridge.
- [x] توثيق Read View وRevision وImport/Export وBackup وClipboard.
- [x] التحقق من نجاح CI على SHA التنفيذ: Notes run 51958677272 (788 tests)، CodeMirror run 51958677258 (246 tests)، Android build run 51958677280 (Success).
- [x] تحديث تقرير التنفيذ بحالة الإغلاق النهائية وSHA/أرقام Actions الفعلية.
- [x] إرفاق تقريري P09.4 وP09.5: [Attachments/Resolver](codemirror6-p09-4-attachments-resolver-ar.md)، [Transfer/Read View](codemirror6-p09-5-transfer-read-view-parity-ar.md).

لا تدّعي هذه المصفوفة تغطية كل جهاز فعلي أو تكافؤ كل tokenizer fallback مع FTS5؛ إنها مصفوفة تتبع للمستهلكين والعقود والاختبارات الموجودة في المصدر.
