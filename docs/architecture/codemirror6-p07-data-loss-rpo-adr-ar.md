# ADR-P07 — عقد فقد البيانات وRPO لمحرر Markdown

**الحالة:** Accepted for the current P07 implementation  
**التاريخ:** 24 ديسمبر 2026  
**النطاق:** CodeMirror 6 WebView editor داخل Observant  
**المرجع:** P07.1–P07.5 في `codemirror6-roadmap-v3-1-execution-details-ar.md`

## السياق

يحتوي مسار المحرر على أربع طبقات حالة مختلفة لا يجوز دمج ضماناتها:

1. **CodeMirror live document:** أحدث نص داخل EditorView؛ قد لا يكون قد وصل إلى Dart.
2. **RevisionChangeOutbox:** دفعات تغييرات في الذاكرة تنتظر ACK أو Snapshot reconciliation.
3. **Dart document mirror:** آخر Revision قبلها Host بعد التحقق من الهوية والترتيب والحدود والـchecksum؛ هي نسخة استرداد داخل الذاكرة وليست تخزيناً دائماً.
4. **SQLite `note_pages.content_md`:** آخر Markdown source أكمل حفظه عبر `NotesRepository.saveMarkdownContent`.

يستخدم `NoteMarkdownEditorScreen` منسق `NoteMarkdownAutosaveCoordinator` ذي debounce=600ms وmaxWait=2s. هذا المنسق يلتقط Snapshot من الشاشة ويحفظها عبر Repository؛ لا يكتب Journal دائماً. يوجد `NoteAutosaveJournalStore` في النظام القديم المبني على NoteBlock، لكنه ليس مسار الاسترداد لمحرر Markdown الحالي.

## القرار

**RPO المعتمد هو آخر نسخة Markdown اكتملت معاملتها في SQLite بنجاح. لا يوجد حد زمني أعلى مضمون للفقد في التنفيذ الحالي.**

- maxWait=2s يحدد موعد بدء محاولة Drain في ظروف تشغيل طبيعية، ولا يضمن وقت اكتمال SQLite transaction.
- قبول ChangeBatch في Dart/ACK لا يعني حفظها في SQLite.
- عند Renderer crash، يستعيد Host آخر Mirror مقبولة؛ لذلك قد تضيع تغييرات ظلت داخل JavaScript ولم تصل إلى Dart.
- عند Force Stop أو process death، لا تبقى ذاكرة CodeMirror أو Outbox أو Mirror. يستعاد آخر Commit مكتمل في SQLite.
- Flush عند Route Pop ينتظر Snapshot المطابقة ثم Repository flush؛ فشل أي منهما يمنع الإغلاق الطبيعي. هذا لا يحول `dispose` أو lifecycle callback إلى ضمان ضد قتل العملية.
- لا تعرض الشاشة نجاح الحفظ النهائي قبل انتهاء Repository write.

## لماذا لا نضيف Journal الآن؟

إضافة Journal جديدة تغيّر عقد التخزين والاسترداد، وتحتاج تحديداً دقيقاً لترتيب durable write قبل ACK، ومخططاً مستقراً، وحدود حجم، وتنظيفاً بعد Commit، ومعالجة تعارض `contentVersion`، وترقيات/ترحيل، واختبارات قتل عملية حقيقية. إنشاء Journal من غير هذه الضمانات قد يعطي شعوراً زائفاً بالحفظ ويخلق مصدر حقيقة ثانياً.

إذا أصبح المطلوب RPO أقصر من «آخر Commit SQLite»، فيجب فتح قرار معماري مستقل لتصميم durable Markdown journal (أو SQLite-backed draft checkpoint) بحيث يكون ترتيب العملية: كتابة checkpoint durable → ACK للمحرر → commit إلى canonical `content_md` → حذف checkpoint بعد تأكيد commit. يجب حينها اختبار crash recovery وidempotency والتعارضات على Android فعلياً قبل تفعيلها.

## أدلة الاختبار

- اختبارات Repository الحالية تثبت تحديث `content_md` و`content_version` ذرياً ضمن SQLite transaction وتغطي optimistic version conflict.
- اختبار P07 في `test/features/notes/note_autosave_recovery_test.dart` يغلق اتصال SQLite ويعيد فتح الملف لإثبات استعادة آخر Commit، وعدم استعادة مسودة لم تصل إلى Repository، ثم استعادة Commit أحدث بعد إعادة فتح ثانية.
- اختبارات Outbox تغطي FIFO وACK ordering/duplicates وtimeout وSnapshot Fence.
- اختبارات Host تغطي Renderer termination واستعادة آخر Mirror ورفض رسائل الجلسة القديمة.
- هذه الاختبارات لا تدعي محاكاة power loss أو قتل عملية Android أثناء SQLite commit. ذلك جزء من قبول الجهاز.

## العواقب

- لا Schema migration ولا تغيير لملكية `content_md`.
- TextField يبقى مسار الرجوع الحالي، ولا يتم تفعيل CodeMirror افتراضياً.
- حالة Dirty/Saving لا تتحول إلى Saved إلا بعد اكتمال الحفظ المعتمد.
- يظل احتمال فقد التغييرات غير الملتزمة قائماً ويجب إظهاره بوضوح في وثائق القبول.
- إغلاق P07 يتطلب مصفوفة Failure Injection على جهاز فعلي، ولا يكفي نجاح CI وحده.


## استرداد WebView وإبلاغ المستخدم

عند بدء استرداد صفحة WebView، تحتفظ الشاشة بمحتوى آخر Mirror معتمد لديها. وعندما يعود Host إلى Ready، تعرض رسالة واضحة بأن المستعاد هو آخر إصدار متزامن وصل إلى التطبيق، وأن تغييرات أحدث بقيت داخل JavaScript ولم تصل إلى Dart قد تكون مفقودة. الرسالة لا تصف النسخة بأنها محفوظة في SQLite؛ تظل حالة الحفظ مرتبطة بنجاح NotesRepository فقط.

## قرار المالك بشأن إغلاق P07 — 24 ديسمبر 2026

اعتمد مالك المشروع إغلاق P07 مع حذف اختبارات Force Stop وCrash لعملية Android قبل/بعد SQLite Commit من نطاق التسليم. هذا **Scope Waiver** وليس نتيجة PASS: الحالات التي لم تُنفذ تصنف WAIVED / NOT RUN، ولا يجوز إظهارها كتغطية ناجحة.

لا يغير القرار عقد RPO أعلاه: آخر Commit مكتمل في SQLite `note_pages.content_md` هو المصدر الدائم. قد تفقد التغييرات التي بقيت في ذاكرة المحرر/Outbox/Mirror ولم تصل إلى Commit عند إنهاء عملية التطبيق. لا يضاف Journal ولا يتغير Schema. يبقى WebView Renderer recovery مساراً منفصلاً وتظل اختبارات Flush/ACK/Reload قائمة.

أزيلت من الكود حقن قتل العملية وقناة Native ومتحكم Instrumentation وخطوات محاكي Android ذات الصلة. لا يمس ذلك `NotesRepository.saveMarkdownContent` أو ذرية معاملته أو اختبارات Repository وAutosave المعتادة.

