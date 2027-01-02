# P09.4 — Attachments and Resolver: تقرير الإغلاق

**الحالة:** مكتملة على مستوى التنفيذ الإنتاجي والاختبارات الآلية.  
**الفرع:** `research/codemirror6-integration-architecture-20261219` — **PR #13**  
**SHA المصدر الذي اجتاز CI:** `e5acfd74b5d43f50c2ad58371caf85d09d2403d3`

## قرار الملكية

- Markdown يحتفظ بمعرّف المرفق فقط في URI من الشكل `observant-attachment://{opaqueId}`.
- SQLite attachment row و`NotesRepository` هما مصدر metadata والملكية والحالة.
- `NoteFileStore` هو المالك الوحيد للتحقق من أن الملف موجود داخل المسار المُدار للصفحة.
- JavaScript لا يفسر مسارات ملفات من Markdown ولا يفتح `file://` ولا يحصل على Native file capability.
- فشل الحل لا يزيل URI من المصدر؛ يعرض حالة unavailable/placeholder فقط.

## مسار التنفيذ الفعلي

1. `NoteAttachmentResolver.attachmentIdFromUri` يقبل scheme/authority محددين فقط، ويرفض userinfo وport وpath وquery وfragment، ثم يتحقق من صيغة ID محدودة.
2. `NoteAttachmentResolver.resolve` يتحقق من وجود الصفحة، وسجل المرفق، وتطابق `pageId`، وعدم الحذف، ووقوع `localPath` ضمن مجلد الصفحة المُدار، ثم يطلب من `NoteFileStore.resolveExistingManagedFile` التحقق من الملف الفعلي وعدم اتباع symlink.
3. `WebViewNoteEditorHost._handleAttachmentRequest` يقبل مفاتيح الرسالة المسموح بها فقط، ويتحقق من editor/request/attachment IDs ومن مطابقة revision الحالية، ويحد الطلبات المعلقة بـ32، ويربط الطلب بـdocument/session/editor/page generations.
4. `NoteMarkdownEditorScreen._resolveEditorAttachmentRequest` يستدعي Resolver من Dart ويحوّل النتيجة إلى `NoteEditorAttachmentDescriptor`.
5. Descriptor يعيد metadata محدودة (fileName/MIME/size/status) ولا يعيد `localPath` أو URI محلياً أو صلاحية قراءة ملف. SVG يعامل كملف لا كقدرة عرض صورة inline.
6. `attachment_bridge.js` يربط الطلب بـopaque attachment ID وrevision وrequestId؛ يرفض stale/replayed/path-bearing/unsafe responses، وينظف الطلبات عند lifecycle changes ويطبق backpressure.

## أدلة الاختبار

| المسار | الحالات المثبتة |
|---|---|
| `test/features/notes/note_attachment_resolver_test.dart` | 6 اختبارات: المرفق المملوك، malformed/missing/cross-page/deleted، الصفحة غير المتاحة، المسارات خارج المجلد، symlink، غياب الملف مع بقاء metadata |
| `test/features/notes/editor/note_editor_attachment_descriptor_test.dart` | 4 اختبارات: metadata محدودة، unavailable placeholder، رفض path-bearing names/MIME/size غير الآمنة، SVG ليس inline capability |
| `test/features/notes/editor/webview_note_editor_host_test.dart` | اختبار إرسال الطلب إلى Dart وإرجاع metadata فقط، واختبار retirement للطلبات عند تبديل session |
| `tool/codemirror6_spike/src/attachment_bridge.test.js` | 5 اختبارات: opaque IDs، correlation، unavailable، stale/replay/path rejection، lifecycle cleanup/backpressure |
| `test/features/notes/note_markdown_editor_screen_test.dart` | إدراج صورة/ملف كـpage-owned attachment، وانتظار acknowledgement من CodeMirror قبل اعتماد استبدال المصدر |
| `test/features/notes/note_media_storage_integration_test.dart` | تكامل SQLite/filesystem لتخزين المرفقات المملوكة للصفحة |

## التحقق

على SHA `e5acfd74b5d43f50c2ad58371caf85d09d2403d3`:
- Notes consolidated validation — run **51960490367**: تحليل Flutter ناجح و**788 اختباراً ناجحاً**.
- CodeMirror 6 validation — run **51960490423**: **246 اختباراً ناجحاً**، بما فيها Host/Bridge/Revision/Lifecycle وRTL/LTR.
- Android build — run **51960490358**: نجاح بوابة Flutter وبناء 32-bit ARM وإصدارات QA المرتبطة.

## حدود الإغلاق

- لم يتطلب الإغلاق تغييراً في SQLite schema أو `content_md` أو ملكية النص الحي.
- لم تُحذف أي خدمة أو واجهة قراءة أو مكوّن قديم.
- هذا الإغلاق يثبت عقد Resolver/Bridge والاختبارات الآلية؛ لا يدّعي إجراء اختبار يدوي على جهاز فعلي في هذه الجلسة.
