
# الخطة المرجعية النهائية لانتقال محرر Observant إلى CodeMirror 6
## الإصدار 3.0 — 15 حزمة مرتبة حسب الأولوية

**تاريخ التحديث:** 20 ديسمبر 2026  
**المستودع:** fayezmohammad29643-hash/r_7f3a91c6d2e84b50  
**الفرع المرجعي:** research/codemirror6-integration-architecture-20261219  
**الفرع عند إعداد التقرير:** 8743c31aa575af238cbca4dd2f653a46c66801c0  
**PR المرجعي:** #13 — مفتوح وDraft وغير مدموج  
**القرار المعماري المستهدف:** Flutter + WebView محلي + CodeMirror 6 الرسمي + Bridge مضبوط + Repository الحالي.

---

# 1. القرار التنفيذي

يعتمد هذا التقرير CodeMirror 6 ليكون محرر النص الحي الوحيد لجسم الملاحظة بعد اجتياز بوابات القبول. لا يعني ذلك تحويل Observant إلى تطبيق ويب أو نقل خدماته إلى JavaScript.

توزيع الملكية النهائي:

| المسؤولية | المالك |
|---|---|
| النص الحي، Caret، Selection، IME، Undo/Redo، Transactions | CodeMirror 6 داخل WebView |
| Syntax Tree التزايدية الخاصة بالمحرر | Lezer داخل CodeMirror |
| Decorations وLive Preview داخل سطح التحرير | CodeMirror Extensions |
| واجهة التطبيق، التنقل، Metadata، الحوارات، منتقي الملفات والصور | Flutter |
| WebView lifecycle، جلسة التحرير، الجسر، المرآة والتعافي | Flutter Editor Host + Bridge |
| الحفظ التلقائي، الإصدارات، التعارضات والمراجعات | NoteMarkdownAutosaveCoordinator + NotesRepository |
| البحث والفهرسة والروابط المرجعية وملكية المرفقات والتصدير | خدمات Observant في Dart |
| التخزين الدائم | SQLite: note_pages.content_md |

**المبدأ الحاسم:** لا يوجد محرران متزامنان على النص نفسه. أثناء جلسة CodeMirror يكون EditorState هو الحالة الحية. Flutter يحتفظ بمرآة متسلسلة لأغراض الحفظ والخدمات والاسترداد، لكنه لا يعيد كتابة النص داخل المحرر مع كل ضغطة مفتاح.

CodeMirror لا يحل محل Flutter، ولا يحل محل Repository، ولا يفهم وحده كل دلالات Observant الخاصة بالروابط والمهام والمرفقات.

---

# 2. تصحيح نقطة ST / Syntax Tree

إذا كان المقصود بـ ST هو Syntax Tree أو شجرة البنية الخاصة بالمحرر، فلا ينبغي إنشاء نظام ST ثانٍ بالتوازي مع CodeMirror.

يعتمد المحرر على شجرة Lezer التي يوفرها تكامل Markdown في CodeMirror:

- تحليل تزايدي متزامن مع حالة المحرر.
- الوصول إلى الشجرة من خلال واجهات CodeMirror مثل <code>syntaxTree</code>.
- استخدام نطاقات العقد لبناء Decorations وLive Preview.
- إعادة استخدام أجزاء التحليل غير المتأثرة وفق آلية المحلل التزايدي.
- عدم إرسال الشجرة إلى Flutter مع كل حرف.
- عدم تحليل المستند كاملاً في Dart في المسار الحرج للكتابة.

**لا تنشأ حزمة مستقلة لبناء EditorSyntaxTree أو EditorAST أو ST موازية.** تكون Lezer هي شجرة المحرر.

لكن هذا القرار لا يعني حذف NoteMarkdownEngine أو NoteMarkdownDocument أو AST الحالي في Dart الآن.

محلل Lezer ينتج بنية نحوية للمحرر، وليس بديلاً كاملاً عن الدلالات التطبيقية الخاصة بـObservant. توثيق @lezer/markdown يوضح أنه محلل Markdown تزايدي، لكنه لا يقوم بإخراج HTML، ولا يتحقق من جميع دلالات CommonMark المرجعية؛ ومن أمثلة ذلك أن التحقق من تعريفات Link References ليس ضمن عمله. لذلك لا نعتبره بديلاً جاهزاً عن محرك Observant الذي يستخرج المراجع ويطبق قواعد التطبيق.

**القرار:**
1. Lezer لشجرة المحرر وDecorations فقط.
2. NoteMarkdownEngine في Dart للخدمات والقراءة والفهرسة والتصدير إلى أن تثبت تغطية بديلة لكل مستهلك.
3. لا يوجد Parser ثالث.
4. لا يمر AST الخاص بـDart عبر Bridge لكل transaction.
5. لا يستهلك المحرر نتيجة تحليل متأخرة من Dart لتحديد مظهر النص الحالي.

---

# 3. ما يستطيع CodeMirror فعله وما لا ينبغي تحميله إياه

## 3.1 مسؤوليات تنتقل إلى CodeMirror

| الوظيفة | القرار |
|---|---|
| تحرير النص الكامل | نعم، EditorView واحد للملاحظة |
| Caret وSelection وIME Composition | نعم، داخل محرر CodeMirror، مع تحقق WebView على الأجهزة |
| Undo/Redo وHistory | نعم، عبر History Extension |
| Transactions وتعديل المصدر | نعم |
| Markdown Syntax Tree | نعم، Lezer |
| Incremental Parsing للمحرر | نعم، Lezer |
| Basic Markdown Highlighting | نعم |
| GFM Tables وTask Lists وStrikethrough وAutolinks | عبر دعم GFM الموجود، بعد مطابقة الصيغة المطلوبة |
| Search/Replace داخل المستند المفتوح | نعم، من إمكانات المحرر |
| Code Fence Language Highlighting | نعم، عبر codeLanguages وLanguageSupport؛ تحميل اللغات المطلوبة فقط |
| Decorations وInline/Block Widgets | نعم، داخل DOM الخاص بالمحرر |
| Source Position Mapping داخل المستند | نعم، عبر Positions وTransaction Mapping |
| Editor Viewport DOM Rendering | نعم، CodeMirror يدير نافذة العرض الخاصة به |

## 3.2 مسؤوليات تبقى في Flutter وDart

- SQLite وRepository وContent Version وConflict Resolution.
- Autosave وRevision History.
- البحث العام في مكتبة الملاحظات وFTS.
- بناء روابط Observant الداخلية: الصفحات، المرفقات، Quran، Dhikr، Schedule Tasks، Anchors وTags.
- التحقق من ملكية المرفق والمسار ووجود الملف وسياسة الاحتفاظ به.
- التصدير والاستيراد والقوالب.
- إدارة WebView والجلسات وتبديل المحرر والرجوع.
- أذونات الملفات والكاميرا والمنتقيات ومشاركة الملفات.
- إعدادات التطبيق وMetadata والتنقل وسجل الأحداث.
- أي عمليات لا ينبغي أن تنفذها JavaScript مباشرة على ملفات النظام أو قاعدة البيانات.

## 3.3 مسؤوليات لا ننشئها الآن

| المكوّن المقترح | القرار | السبب |
|---|---|---|
| ST أو Syntax Tree موازية لـLezer | حذف من الخطة | تكرار لا يضيف قيمة للمحرر |
| Flutter Render Tree موازية لشجرة CodeMirror | لا تُبنى للمحرر | CodeMirror يملك DOM/Decorations الخاصة بمساحة التحرير |
| Viewport Layout Index خاص بالمقاطع النصية داخل المحرر | لا يُبنى الآن | لا حاجة إلى إعادة تنفيذ فهرسة Viewport التي يديرها CodeMirror لنصه |
| Safe Composition Prototype لنسخ DOM إلى Flutter | يُحذف من نطاق الانتقال | سيخلق مسارين للعرض دون حاجة مثبتة |
| Text Layout Virtualization بواسطة TextPainter | لا تُبنى | لا يوجد قياس يثبت أن تخطيط النص هو عنق الزجاجة؛ CodeMirror يستخدم تخطيط DOM |
| Table Parser مخصص | لا يُبنى قبل التحقق من GFM | دعم Lezer لـGFM يتضمن Table |
| محرر متداخل لكل Code Block | خارج النطاق | المطلوب تلوين وعرض، لا محرر داخل محرر |
| Cache عام شامل قبل الحاجة | لا يُبنى | يضاف Cache محدد فقط للعناصر الثقيلة بعد قياسها |

**استثناء مهم:** CodeMirror لا ي virtualize تلقائياً أي Widgets Flutter خارج WebView. إذا قررنا إبقاء مكوّن ثقيل خارج DOM للمحرر، فستحتاج تلك الطبقة إلى سياسة عرض مستقلة. لا ننشئ هذه البنية احتياطياً قبل وجود مكوّن فعلي وقياس يثبت الحاجة إليها.

---

# 4. قرار الإبقاء والحذف

## 4.1 يبقى الآن

| الوحدة | القرار | التبرير |
|---|---|---|
| NoteMarkdownEngine | إبقاء | خدمات Observant والتحليل الدلالي والمراجع |
| NoteMarkdownAst | إبقاء | يستهلكه Renderer والخدمات الحالية؛ ليس شجرة المحرر الجديد |
| NoteMarkdownView | إبقاء | مستخدم في القراءة ومعاينات المراجعات؛ لا يستبدل بمجرد تغيير سطح التحرير |
| NotesRepository | إبقاء | المصدر الدائم والتعارضات والحفظ |
| NoteMarkdownAutosaveCoordinator | إبقاء مع Adapter | يعاد توصيل مصدر Snapshot بالمرآة بدلاً من TextEditingController |
| NotePage / content_md / content_version | إبقاء | لا حاجة لتغيير مخطط البيانات بسبب CodeMirror |
| NoteReferenceIndex وNotesSearchIndex | إبقاء | الفهرسة والمراجع ليست من مسؤولية محرر النص |
| خدمات المرفقات وNoteFileStore وResolvers | إبقاء | ملكية الملفات والتحقق منها يجب أن تبقى في Dart |
| NoteMarkdownEditorScreen وواجهات التنقل | إبقاء مع تعديل | تُحقن فيها واجهة EditorHost بدلاً من بناء TextField مباشرة |
| TextField Markdown Editor الحالي | إبقاء مؤقتاً كمسار رجوع | هو fallback الحقيقي المتاح حالياً، وليس Quill |
| flutter_math_fork | إبقاء مؤقتاً | مستخدم في عارض Flutter الحالي حتى اكتمال تكافؤ عرض Math |
| mermaid_flutter | إبقاء مؤقتاً | مستخدم في عارض Flutter الحالي حتى اكتمال تكافؤ Mermaid |
| markdown Dart package | إبقاء | يعتمد عليه NoteMarkdownEngine الحالي |
| webview_flutter الحالي | إبقاء مع التثبيت المدروس | المضيف المقترح لـCodeMirror، مع عدم تغيير minSdk عرضياً |

## 4.2 يُحذف بعد الإطلاق المستقر، لا قبله

الفرع يحتوي على بقايا مسار Quill السابق. الأدلة الحالية تشير إلى أن مسار فتح الملاحظة الرئيسي أصبح NoteMarkdownEditorScreen، وأن NotePageEditorScreen واجهة توافقية تحوّل إليه. كما تصف وثيقتا Phase 4 وPhase 5 محرر Markdown بأنه المصدر الحي، وتضعان إزالة Quill/NoteBlock المتبقية ضمن Phase 9.

| الوحدة | القرار النهائي |
|---|---|
| flutter_quill | إزالة بعد فحص جميع imports والمستهلكين |
| dart_quill_delta | إزالة بعد زوال كل مستهلكي Delta |
| note_unified_editor.dart | إزالة بعد التحقق من عدم وجود Route أو مستهلك إنتاجي |
| note_quill_embed_builders.dart | إزالة مع مسار Quill/Embeds القديم |
| note_quill_document_codec.dart | إزالة بعد حذف المستهلكين |
| note_document_codec.dart | إزالة إذا لم يعد هناك مستهلك غير Quill |
| NoteBlock / NoteDocument والـCodecs القديمة | إزالة تدريجياً بعد حصر المستهلكين المتبقين |
| اختبارات Quill القديمة | تُحذف أو تستبدل باختبارات Markdown/CodeMirror مكافئة |
| NoteBlockRenderBoundary والاختبارات التابعة | تُحذف فقط إن لم يبق لها استخدام آخر بعد حصر Call Sites |

**لا أعتبر Quill مسار الرجوع المطلوب.** مسار الرجوع هو محرر Markdown الحالي المبني على TextField. لا نحتاج الاحتفاظ بمحررين قديمين.

## 4.3 ما لا يُحذف مع Quill

لا تحذف NoteMarkdownEngine أو NoteMarkdownAst أو NoteMarkdownView أو Repository أو content_md عند إزالة Quill. هذه ليست أجزاء من Quill؛ إنها أجزاء من بنية Markdown الحالية.

ولا تحذف flutter_math_fork أو mermaid_flutter لمجرد أن CodeMirror أصبح المحرر؛ فـCodeMirror لا يوفّر بنفسه renderer معادلات أو Mermaid. تبقى حزم Flutter إلى أن تنتقل كل أسطح القراءة التي تستخدمها إلى تنفيذ بديل مختبر أو يثبت عدم حاجتها.

---

# 5. البنية النهائية المستهدفة

    شاشة الملاحظة في Flutter
             |
             v
       NoteEditorHost
             |
             v
       Local WebView
             |
             v
       CodeMirror EditorView
             |
             +---- EditorState / Selection / History
             |
             +---- Lezer Syntax Tree
             |          |
             |          v
             |     Decorations / Live Preview
             |          |
             |          +---- Callout
             |          +---- GFM Table
             |          +---- Math Widget
             |          +---- Mermaid Widget
             |          +---- Code Highlighting
             |
             v
       Versioned Bridge
             |
             v
       Flutter Document Mirror
             |
             +---- Autosave Coordinator
             |          |
             |          v
             |     NotesRepository
             |          |
             |          v
             |     SQLite content_md
             |
             +---- Observant Services
                        |
                        +---- Search / FTS
                        +---- Reference Index / Backlinks
                        +---- Attachment Resolver
                        +---- Export / Import
                        +---- Revision Services

مبدأ الملكية:
- CodeMirror يملك النص الحي خلال الجلسة.
- Flutter يملك المرآة وآليات التطبيق.
- Repository يملك النسخة الدائمة.
- لا يُعاد إرسال النص من Flutter إلى CodeMirror لمجرد تأكيد كل حرف.
- أي استبدال خارجي يجب أن يكون أمراً صريحاً مرتبطاً بـexpectedRevision.

---

# 6. قاعدة Source Positions وDecorations وScroll

لا ننشئ NoteMarkdownPositionMap عاماً يعيد بناء ربط مستقل بين Source وDisplay داخل Flutter.

داخل CodeMirror:
- مواضع المحرر هي مواضع النص.
- التغييرات تمر عبر Transactions.
- تستخدم خريطة التغيير لتحويل مواضع Decorations والنطاقات التي بقيت صالحة.
- CodeMirror يتولى القياس المرئي واستعلامات الموضع مثل coordsAtPos وposAtCoords عند الحاجة.
- ترسل Flutter أوامر مبنية على Source Offset أو Identifier مستقر، ولا تحاول حساب إحداثيات DOM بنفسها.

عند وجود نتيجة بحث بعيدة:
1. تعيد خدمة Dart نتيجة مرتبطة بالملاحظة ونطاق المصدر.
2. يرسل Flutter أمر goToSourceRange إلى EditorHost.
3. يطبق CodeMirror الانتقال إلى النطاق ويكشفه في Viewport.
4. لا يبني Flutter Widget لكل فقرة للوصول إلى النتيجة.

Scroll Anchoring:
- لا تُنشأ طبقة Flutter Scroll Anchor للمحرر النصي.
- إذا غيّر Math أو Mermaid Widget داخل CodeMirror ارتفاعه، يفحص استقرار الموضع في اختبارات المحرر.
- لا يُضاف Anchor Plugin مخصص إلا إذا ثبت انزياح القراءة بقياس وإعادة إنتاج.
- أي مكوّن خارج WebView يظل خارج عقد Viewport الخاص بـCodeMirror.

Cache والمهام غير المتزامنة:
- لا نضع Cache للنص أو AST الكامل داخل Flutter لكل transaction.
- Math وMermaid فقط يحتاجان Cache عرض محدداً عند ثبوت فائدته.
- مفتاح Cache يتضمن Source Hash ونوع Renderer وإصداره وأي إعداد يؤثر على الناتج.
- أي نتيجة غير متزامنة تحمل documentId وrevision وstable block identity.
- تُهمل النتيجة إذا تغير revision أو المصدر أو خرج المكوّن من دورة حياته.
- لا تخزن Controllers أو FocusNodes أو حالات IME داخل Cache عام.

---

# 7. ترتيب الحزم الخمس عشرة

| الأولوية | الحزمة | المخرج |
|---:|---|---|
| 1 | P01 — بوابة جدوى WebView على جهاز فعلي | Go / Go بقيود / No-Go |
| 2 | P02 — أساس المستودع والقرارات والقياس | CI صالح وADR وخط أساس صحيح |
| 3 | P03 — WebView Host والإقلاع المحلي والأمان | مضيف إنتاجي قابل للاختبار |
| 4 | P04 — Bridge Contract والمرآة | بروتوكول متسلسل ومختبر |
| 5 | P05 — CodeMirror Core Editor | تحرير نص واحد فعلياً |
| 6 | P06 — تجربة الجوال وأوامر التحرير | Keyboard/IME/Selection/Clipboard |
| 7 | P07 — Lifecycle والاسترداد | Flush/Crash/Reload/Reopen |
| 8 | P08 — ربط Autosave وRepository | Markdown دائم دون تغيير Schema |
| 9 | P09 — خدمات Observant والتكافؤ الدلالي | Search/Links/Attachments/Export |
| 10 | P10 — Lezer وMarkdown الأساسي وDecorations | Live Preview أساسي وتلوين Code |
| 11 | P11 — Callout وامتدادات Observant الأساسية | Callout آمن وقابل للتحرير |
| 12 | P12 — GFM Tables | عرض وتحرير المصدر للجداول |
| 13 | P13 — Math | معادلات محلية مع Fallback |
| 14 | P14 — Mermaid | مخططات محلية كسولة وآمنة |
| 15 | P15 — القبول والإطلاق وإزالة Quill | Cutover تدريجي وتنظيف نهائي |

لا يبدأ العمل في الحزمة التالية قبل نجاح بوابة الحزمة الحالية، إلا في أعمال توثيق أو إصلاح CI مستقلة لا تغيّر الاعتماديات.

---

# 8. تفاصيل الحزم والوحدات

## P01 — بوابة جدوى CodeMirror/WebView على أجهزة فعلية
**الأولوية:** 1 — مانع بدء بقية التنفيذ.

**الهدف:** إثبات أن CodeMirror داخل WebView يستطيع تحرير العربية والنص المختلط فعلياً على المنصات المستهدفة قبل بناء طبقات الإنتاج.

### الوحدات

**P01.1 — Device Matrix**
- اختيار أجهزة Android من مصنعين مختلفين.
- إضافة iOS فقط إذا كان ضمن نطاق إصدار التطبيق.
- تسجيل OS Version وWebView/WKWebView Version وFlutter Version ونوع لوحة المفاتيح.
- عدم الاكتفاء باختبار Widget أو Chrome Desktop.

**P01.2 — Arabic/RTL/IME**
- كتابة عربية متصلة وتشكيل.
- عربي/إنجليزي وأرقام ورموز في السطر نفسه.
- Emoji وعلامات مركبة.
- Gboard وكيبورد الشركة المصنّعة، وكيبورد iOS عند الحاجة.
- Composition وAutocorrect والاقتراحات والحذف والانتقال بالمؤشر.
- التأكد من عدم فقد حرف أو تكراره عند تأخر Bridge.

**P01.3 — Mobile Editing**
- تحديد النص والمقابض.
- Copy/Cut/Paste.
- فتح وإغلاق لوحة المفاتيح.
- الضغط المطول والقائمة السياقية.
- Hardware Keyboard إن كانت ضمن الأجهزة المدعومة.
- تكبير النص وإمكانية الوصول.

**P01.4 — Lifecycle Smoke**
- فتح WebView وإغلاقها.
- الانتقال إلى الخلفية ثم العودة.
- إعادة إنشاء WebView.
- قياس زمن جاهزية المحرر والذاكرة الأولية.

**مخرج الحزمة:** تقرير جهاز ونسخة نظام ومقاطع إعادة إنتاج وقرار صريح.

**القبول:**
- Go: لا حروف مفقودة أو مكررة، وIME وSelection قابلان للاستخدام.
- Go بقيود: مشكلة محصورة بجهاز أو Keyboard مع حل موثق.
- No-Go: مشكلة جوهرية في الكتابة العربية أو التركيز؛ يوقف خيار WebView قبل استثمار بقية الحزم.

**ملاحظة المرحلة الثالثة:** لا تعاد اختبارات المرحلة الثالثة المكتملة التي أكد المالك أنها اختُبرت على هاتف فعلي. هذه الحزمة تختبر CodeMirror/WebView تحديداً، وهي تقنية إدخال مختلفة، ولا تعتبر اختبار المرحلة الثالثة بديلاً عنها.

## P02 — أساس المستودع والقرارات والقياس
**الأولوية:** 2 — مانع قبل بناء الإنتاج.

### الوحدات

**P02.1 — Branch/CI Baseline**
- إعادة قراءة HEAD والفرع وPR عند بدء التنفيذ، لا الاعتماد على SHA هذا التقرير للأبد.
- حل فشل CI الحالي في تنسيق note_transfer_service.dart قبل اعتبار فشل أو نجاح الاختبارات دليلاً على سلامة التطبيق.
- فصل الإخفاقات السابقة عن نتائج التغييرات الجديدة.
- تشغيل التحليل والاختبارات الكاملة بعد إصلاح السبب.

**P02.2 — Dependency/Platform ADR**
- مراجعة webview_flutter ونسخة Android implementation المثبتة.
- التحقق من minSdk الناتج فعلياً من Workflow.
- التحقق من iOS deployment target وبناء iOS إذا كان ضمن نطاق الإصدار.
- منع رفع minSdk أو تغيير iOS target ضمنياً.
- تثبيت npm lockfile واستخدام npm ci في CI.
- مراجعة تراخيص الحزم وأحجام الأصول.

**P02.3 — Existing Editor Baseline**
- قياس فتح محرر TextField الحالي على نفس الجهاز والملف الذي سيُستخدم لاحقاً لمقارنة CodeMirror.
- تسجيل p50/p95 لزمن الجاهزية والكتابة وFrame Build/Raster والذاكرة.
- قياس عدد Widgets/Render Objects فقط إذا كانت أداة القياس تقدمها بدقة.
- حفظ fixtures ثابتة لمستند صغير ومتوسط وكبير وكثيف.

**P02.4 — Reuse Existing Database Benchmark**
- الاحتفاظ باختبار notes_performance_benchmark_test.dart كخط أساس لطبقة البيانات.
- عدم إعادة بناء اختبار 64 صفحة و6,144 فقرة دون سبب.
- عدم استخدام أرقام Runner لادعاء أن أداء WebView على الهاتف مقبول.
- إضافة قياسات واجهة منفصلة، لا تكرار قياسات Repository.

**مخرج الحزمة:** ADRs ونتائج CI وخط أساس موثق وقرار الإصدارات.

**القبول:** CI الشامل أخضر، التحليل والاختبارات قابلة للتفسير، وأساس المنصات والتبعيات مثبت.

## P03 — WebView Host والإقلاع المحلي والأمان
**الأولوية:** 3.

### الوحدات

**P03.1 — NoteEditorHost**
- إنشاء Interface يفتح المستند ويغلقه ويرسل Commands ويطلب Flush ويستقبل Events.
- توفير Fake Host لاختبارات Flutter دون WebView.
- توفير WebView Host للإنتاج.
- عدم ربط NoteMarkdownEditorScreen مباشرة بكائن WebViewController.

**P03.2 — Local Asset Bootstrap**
- ترقية Spike الحالي بدلاً من إنشاء مشروع JavaScript مكرر.
- بناء CodeMirror محلياً ضمن Assets.
- تحميل الموارد من Flutter Assets فقط.
- عدم استخدام CDN أو Fetch خارجي أثناء التحرير.
- التحقق من جاهزية الصفحة والحزمة وإصدار البروتوكول قبل إرسال النص.

**P03.3 — Lifecycle**
- معالجة إنشاء/إعادة إنشاء/Dispose للمضيف.
- عدم إرسال Commands قبل editorReady.
- منع تطبيق Events بعد Dispose أو من Page/Editor Generation أقدم.
- فصل دورة حياة صفحة WebView عن دورة المستند؛ فتح مستند جديد لا ينشئ EditorView ثانية.
- إعادة بناء الصفحة عند فشل main-frame أو فشل فحص الصحة بعد Resume، مع استعادة آخر Mirror مقبولة وتدوير Editor ID.
- يسمح Retry اليدوي بعد نفاد المحاولة التلقائية بإعادة إنشاء Controller وإرسال `_body.text` الحالي دون الرجوع إلى نسخة SQLite قديمة.
- إغلاق المستند يمسح النص الحي، وDispose يحرر EditorView والموارد.
- يتطلب Android renderer termination الفوري Callback أصلياً onRenderProcessGone؛ لا يستعاض عنه بأخطاء الموارد العامة.

تنفيذ P03.3 المضاف إلى PR #13: Driver قابل للحقن، أجيال Host/Page/Document منفصلة، استعادة Mirror عند إعادة تحميل الصفحة، فحص Resume، Singleton EditorView، واختبارات Regression مستقلة. التنفيذ لا يدّعي بعد اختبار renderer kill على جهاز Android فعلي أو اكتمال P03.3 قبل توصيل Callback الأصلي والتحقق الميداني.

**P03.4 — Security**
- CSP تمنع scripts وstyles والاتصالات غير المصرح بها.
- رفض التنقل إلى مواقع خارجية من سطح المحرر.
- منع تشغيل HTML غير موثوق من Markdown.
- التحقق من جميع رسائل Bridge.
- لا يوجد API JavaScript عام للوصول إلى الملفات أو SQLite أو الأذونات.
- الروابط الخارجية تمر عبر Flutter Policy/Launcher.
- لا تُمرر مسارات ملفات النظام الخام إلى JavaScript.

**المخرج:** Host إنتاجي ومضيف Fake واختبارات Lifecycle وأمان.

**القبول:** فتح محلي دون شبكة، لا تنقل غير مصرح، لا رسائل بعد Dispose، وإمكان اختبار الشاشة دون Platform View.

## P04 — Bridge Contract والمرآة
**الأولوية:** 4.

### الوحدات

**P04.1 — Shared Protocol**
- تحديد Schema وFixtures مشتركة يستخدمها Dart وJavaScript.
- كل رسالة تحمل protocolVersion وdocumentId وsessionId وeditorId.
- قائمة أنواع رسائل Allowlist.
- حدود لحجم الرسالة وعدد Changes في الدفعة.
- لا تتضمن السجلات نص الملاحظة.

**P04.2 — Revision Contract**
- تعريف revision واحد واضح لكل حالة مستند.
- كل Change Batch يحتوي baseRevision وrevision الناتج.
- يجب أن تكون revision الناتجة هي baseRevision + تسلسل متفق عليه، لا توجد قيم Revision مزدوجة أو متضاربة بين Envelope وPayload.
- رفض الدفعات المكررة والقديمة والمتقدمة على المرآة.
- لا يُعاد ترتيب عمليات دفعة واحدة إلا وفق عقد الإحداثيات الموثق.

**P04.3 — UTF-16 Changes**
- تثبيت UTF-16 code-unit offsets للطرفين.
- توثيق أن النطاقات تعود إلى المستند السابق للمعاملة.
- اختبار Emoji وCombining Marks والعربية.
- تطبيق التغييرات المتعددة بترتيب يحافظ على الإحداثيات الأصلية.

**P04.4 — Mirror**
- مستند مرآة واحد في Dart لكل Session.
- تطبيق Batch واحدة فقط إذا كان baseRevision مطابقاً.
- عند أي فجوة أو خطأ: لا تطبق جزءاً من الدفعة؛ اطلب Snapshot كاملة.
- لا يعتبر Mirror محفوظاً دائماً قبل تأكيد Repository.

**P04.5 — Snapshot Correlation**
- كل طلب Snapshot له requestId فريد.
- لا تقبل إجابة لا تطابق الطلب الجاري.
- لا تسمح Snapshot أقدم من mirror.revision باستبدال المرآة.
- لا تقبل Snapshot من session منتهية.
- تحقق من طول النص وChecksum بعد ضبط خوارزمية وEncoding موحدين.
- يحدّد صراحةً ما إذا كانت Snapshot تلغي الدفعات السابقة أو اللاحقة.

**P04.6 — Backpressure**
- CodeMirror يطبق transaction ويحدث DOM فوراً.
- إرسال الرسائل لا يحجب مسار الكتابة.
- دمج التغييرات المتراكمة في دفعات متسلسلة.
- قياس زمن تراكم الرسائل وحجم Outbox.
- لا تتطلب كل ضغطة مفتاح Round Trip إلى Flutter.

**المخرج:** Bridge Protocol v2 وMirror tests وProperty tests بين JS وDart.

**القبول:** لا divergence غير مفسر، ولا قبول لرسالة Stale، ولا فقد لترتيب Transaction في اختبارات الضغط والرسائل المتأخرة.

## P05 — CodeMirror Core Editor
**الأولوية:** 5.

### الوحدات

**P05.1 — Single EditorView**
- إنشاء EditorState من content_md وEditorView واحدة للملاحظة.
- CodeMirror هو Text Input الحقيقي، لا TextField موازٍ.
- لا يتم إنشاء EditorView لكل فقرة أو Block.
- إزالة محرر Spike التجريبي من كونه شاشة منفصلة بعد ترقية المضيف.

**P05.2 — Basic Editing**
- الكتابة، الحذف، الاستبدال، الأسطر، المؤشر والتحديد.
- History Extension للـUndo/Redo.
- Line Wrapping والسلوك المتفق عليه مع شاشة الملاحظة الحالية.
- تحديث Theme وTypography ليتناسب مع Observant.

**P05.3 — Transaction Flow**
- updateListener أو واجهة الأحداث ترسل تغييرات المستند.
- لا ترسل Flutter النص كاملاً بعد كل Transaction.
- الأوامر الخارجية تكون Transactions صريحة فقط.
- حفظ مصدر Markdown كما كتبه المستخدم دون تحويل إلى HTML.

**P05.4 — Feature Flag**
- تشغيل CodeMirror على حسابات الاختبار فقط.
- اختيار TextField أو CodeMirror من Flag واحد على مستوى المحرر.
- لا يوجد Flag يسمح بتشغيل محررين على المستند نفسه.

**المخرج:** شاشة تحرير حقيقية على CodeMirror مع TextField fallback.

**القبول:** نص مطابق للمصدر، Undo/Redo، إعادة فتح سليمة، وتحقق أن مسار TextField غير نشط عندما يعمل CodeMirror.

## P06 — تجربة الجوال وأوامر التحرير
**الأولوية:** 6.

### الوحدات

**P06.1 — Focus/Keyboard**
- توحيد Focus بين Flutter وWebView.
- منع فقدان التركيز عند فتح القوائم والحوار وإغلاقهما.
- إظهار لوحة المفاتيح وإخفاؤها في التوقيت الصحيح.
- إعادة التركيز إلى CodeMirror بعد أوامر Toolbar.

**P06.2 — IME/Bidi**
- المحافظة على composing range كما تديره منصة الإدخال.
- عدم تعديل النص أو نقل Selection أثناء Composition النشطة.
- اختبار النص العربي والمختلط والرموز والتشكيل.
- عدم تطبيق Auto-indent أو Pair Insertion على نص IME الجاري إذا كان سيكسر Composition.
- تعريف سلوك Enter وBackspace/Delete على مستوى CodeMirror Commands.

**P06.3 — Clipboard/Selection**
- نسخ وقص ولصق نص عادي وMarkdown.
- تحديد الكلمة والفقرة وكل المستند.
- قائمة السياق والضغط المطول.
- اختبار Multi-line Paste والروابط والصور المرجعية.

**P06.4 — Toolbar Commands**
- تحويل Bold/Italic/Heading/List/Quote/Checklist/Code/Link إلى أوامر CodeMirror.
- كل أمر ينفذ Transaction داخل نفس المستند.
- الحفاظ على Selection بعد الإدراج.
- عدم بناء TextEditingValue في Flutter لتعديل جسم الملاحظة بعد اعتماد CodeMirror.

**P06.5 — Find/Replace**
- البحث داخل المستند المفتوح في CodeMirror.
- الإبقاء على البحث العام للملاحظات في Repository/FTS.
- نتائج البحث العامة تفتح الصفحة ثم ترسل Source Range للمحرر.

**المخرج:** تجربة كتابة جوال متكافئة مع العقد الحالي.

**القبول:** لا تغيير مفقود للمؤشر أو IME، والـToolbar والنسخ والبحث تعمل على المستند نفسه، مع نتائج أجهزة فعلية.

## P07 — Lifecycle والاسترداد
**الأولوية:** 7.

### الوحدات

**P07.1 — Flush Boundary**
- طلب Snapshot authoritative قبل الحفظ النهائي أو Route Pop أو انتقال التطبيق إلى الخلفية أو Dispose.
- انتظار رد Snapshot المطابق للطلب، ثم مقارنة revision والchecksum مع المرآة.
- عدم الاعتماد على مؤقت JavaScript عند تعليق التطبيق.

**P07.2 — WebView Crash**
- كشف انقطاع المضيف أو WebView process termination.
- وقف استقبال رسائل الجلسة المنتهية.
- إعادة إنشاء المحرر من آخر مصدر صالح.
- الاحتفاظ بآخر Mirror مقبول وعدم استبداله بمصدر فارغ من WebView جديد.

**P07.3 — Outbox/Acknowledgement**
- الاحتفاظ بعمليات JS المرسلة وغير المؤكدة حتى Ack أو Snapshot reconciliation.
- استئناف الإرسال بعد انقطاع قابل للتعافي.
- قياس الفجوة بين آخر Transaction محلية وآخر Revision مقبولة في Flutter.

**P07.4 — Data Loss Contract**
- لا يكتب في الوثيقة أن المرآة تضمن عدم فقد أي حرف دون دليل.
- إذا انهار WebView قبل وصول آخر Batch إلى Flutter، فقد لا تحتوي المرآة على أحدث حرف.
- يحدد ADR هدف RPO المقبول.
- إذا كان المطلوب ضمان أقوى من آخر Batch مقبولة، يدرس Journal متين مناسب لـWebView/Native مع اختبار Crash فعلي؛ لا يقدّم وعداً غير مثبت.
- يظل Repository هو مصدر الاسترداد الدائم بعد انهيار العملية بالكامل.

**P07.5 — Lifecycle Tests**
- إيقاف/تشغيل التطبيق.
- إنهاء WebView.
- إعادة تحميل الصفحة المحلية.
- تأخر الرسائل.
- فقد Ack.
- تكرار Snapshot.
- تحرير سريع ثم خروج فوري.

**المخرج:** سياسة استرداد موثقة واختبارات Crash/Reload.

**القبول:** لا تُطبق رسالة من جلسة ميتة، ولا تستبدل نسخة أحدث بأخرى أقدم، ويكون نطاق الفقد المحتمل معلناً ومختبراً.

## P08 — Autosave وRepository
**الأولوية:** 8.

**قاعدة إعادة الاستخدام:** لا يعاد بناء نظام حفظ جديد. الموجود في Markdown persistence هو الأساس.

### الوحدات

**P08.1 — Mirror Snapshot Adapter**
- استبدال TextEditingController في captureSnapshot بمصدر Mirror المعتمد.
- لا يطلب Autosave النص من Widgets.
- لا تُحفظ شجرة Lezer ولا DOM ولا Decoration State.

**P08.2 — Existing Coordinator**
- الاحتفاظ بـNoteMarkdownAutosaveCoordinator.
- الاحتفاظ بـDebounce وMaxWait والتسلسل وRetry.
- إذا حدث تعديل أثناء حفظ سابق، تحفظ المرآة الأحدث بعد انتهاء العملية الأولى.
- لا يجرى حفظان متزامنان للملاحظة نفسها.

**P08.3 — Repository**
- استعمال NotesRepository.saveMarkdownContent.
- المحافظة على content_version وNoteContentConflictException.
- لا تعديل في SQLite Schema لمجرد تغيير المحرر.
- لا تنشئ جدولاً موازياً لحفظ نسخة Quill أو HTML.

**P08.4 — Revisions**
- الاستمرار في حفظ note_revisions.content_md.
- الاستعادة تعيد المصدر إلى CodeMirror بأمر Replace صريح وexpectedRevision.
- لا يُعاد إنشاء ميتاداتا أو مرفقات من Widgets العرض.

**P08.5 — Close Protection**
- لا يسمح بالخروج مع Dirty state دون Flush أو تأكيد مسار استرداد.
- يعرض Conflict للمستخدم دون الكتابة فوق نسخة أحدث.

**المخرج:** حفظ تلقائي يعمل مع EditorHost دون تغيير صيغة التخزين.

**القبول:** Round-trip كامل، تعارضات نسخ، Revision Restore، خروج/عودة، ولا اعتماد على AST أو Widgets لحفظ المصدر.

## P09 — خدمات Observant والتكافؤ الدلالي
**الأولوية:** 9.

هذه الحزمة تحافظ على خدمات التطبيق، لا تعيد تنفيذها داخل JavaScript.

### الوحدات

**P09.1 — NoteMarkdownEngine (مكتملة)**
- أُغلق تدقيق المستهلكين عند HEAD `f33d2d22780643d5ee8e8b7ae6dfc7dd071926f9` بعد مسح كل ملفات Dart الـ248 في `lib/` و`test/`، وربط المستهلكين باختباراتهم؛ راجع [تقرير إغلاق P09.1](codemirror6-p09-1-engine-consumer-audit-ar.md).
- يبقى المصدر التحليلي للخدمات الحالية.
- لا يُشغّل في المسار الحرج لكل حرف.
- يمكن تشغيله على Snapshot معتمدة بعد الحفظ أو عند طلب خدمة تحتاج التحليل الكامل.

**P09.2 — References and Backlinks (مكتملة)**
- اكتملت مراجعة NoteReferenceIndex ومسار إعادة البناء وإبطال الفهرس وحل الأهداف وBacklinks.
- أضيفت اختبارات لتعدد الروابط/Embeds، دورة أرشفة الهدف واستعادته، ومنع Backlinks الاعتباطية للـWiki Links الملتبسة.
- لم يلزم تغيير إنتاجي أو Schema؛ راجع [تقرير إغلاق P09.2](codemirror6-p09-2-references-backlinks-ar.md) لتفاصيل دلالات الحالة وحدود التحقق.

**P09.3 — Search (مكتملة)**
- اكتمل تدقيق NotesSearchIndex/FTS وRepository ودورة حياة الإسقاط والرجوع الحرفي.
- ثُبت عقد Source Range ونسخة المحتوى، وإعادة التحقق من النتيجة قبل الانتقال إلى CodeMirror.
- أضيفت اختبارات لنتائج FTS ذات النطاقات المصدرية، والنتائج التي تطابق العنوان فقط، واستبعاد المؤرشف/المحذوف، وتحديث النتائج بعد Commit أحدث.
- لا تغيير في الإنتاج أو SQLite schema؛ راجع [تقرير إغلاق P09.3](codemirror6-p09-3-search-indexing-ar.md).
- لا فهرس موازٍ في JavaScript أو Lezer أو Widgets؛ البحث العام يبقى في Dart/SQLite.

**P09.4 — Attachments (مكتملة)**
- أُغلق Resolver/Descriptor/Host/JavaScript bridge مع تحقق page ownership وmanaged path وfile existence، ورفض stale/replayed/path-bearing responses.
- لا يمرر JavaScript مساراً محلياً أو file:// أو Native capability؛ الفشل ينتج Placeholder ولا يمحو Markdown.
- أدلة الإغلاق والاختبارات في [تقرير P09.4](codemirror6-p09-4-attachments-resolver-ar.md).

**P09.5 — Export/Import/Backup/Read View (مكتملة)**
- ثبتت دورة Markdown export/import وBundle backup/import مع attachment checksum/bytes وID rebinding وmanifest/path/size validation.
- ثبتت قراءة AST وNoteReadingView والمراجعات واستعادة Markdown مع إبقاء `content_md` مصدراً دائماً.
- Bundle backup موكل إلى `NoteTransferService`؛ لا خدمة Backup موازية ولا تصدير DOM/AST.
- أدلة الإغلاق في [تقرير P09.5](codemirror6-p09-5-transfer-read-view-parity-ar.md).

**P09.6 — Service Parity Matrix (مكتملة)**
- أُنشئت مصفوفة تربط كل خدمة بمصدرها ومستهلكي الإنتاج وعقد CodeMirror/Host واختبارات الإثبات.
- توثق حدود Lezer وDart، نطاقات UTF-16 وإصدارات المحتوى، المرفقات، النقل، القراءة، revisions وclipboard.
- راجع [مصفوفة تكافؤ الخدمات P09.6](codemirror6-p09-6-service-parity-matrix-ar.md).

**المخرج:** مصفوفة خدمة × مستهلك × اختبار تثبت عدم اعتماد الخدمات على محرر Quill.

**القبول:** البحث والمراجع والمرفقات والتصدير والقراءة تعمل بالمحتوى نفسه قبل وبعد CodeMirror.

## P10 — Lezer وMarkdown الأساسي وDecorations
**الأولوية:** 10.

هذه الحزمة تلغي الحاجة إلى ST مستقل للمحرر.

### الوحدات

**P10.1 — Markdown Language**
- ضبط parser من @codemirror/lang-markdown.
- اختيار CommonMark أو Markdown/GFM بحسب مواصفة Observant.
- إضافة GFM عند الحاجة بدلاً من إعادة كتابة Table وTask List وStrikethrough وAutolink.
- Fixtures للتحقق من سلوك المساحات والقوائم والعناوين والروابط والأسطر.

**P10.2 — Live Preview Core**
- إخفاء علامات التنسيق أو تخفيف ظهورها بحسب موضع Caret.
- إظهار علامات Markdown للمقطع النشط عند الحاجة إلى تحرير المصدر.
- تحويل Bold/Italic/Inline Code/Links إلى Decorations مناسبة.
- لا يُعدّل النص الأصلي لمجرد إخفاء Syntax.

**P10.3 — Decoration Model**
- استخدام Mark Decorations للنصوص البسيطة.
- استخدام Replace/Widget Decorations فقط للعناصر التي تحتاج مكوناً مرئياً مستقلاً.
- لا تحول كل Token إلى Widget.
- تحديث النطاقات عبر Transactions، وليس عبر إعادة بناء شجرة Flutter.

**P10.4 — Code Fences**
- دعم Fenced Code Block ضمن Markdown Parser.
- استخدام codeLanguages/LanguageDescription للغات المطلوبة فقط.
- تحميل اللغات كسولاً.
- Code Block نص قابل للتحديد؛ لا محرر متداخل.
- إيقاف أي HTML execution في محتوى الكود.

**P10.5 — Viewport**
- الاستفادة من نافذة العرض التي يوفرها CodeMirror لسطح المحرر.
- اختبار المستندات الطويلة والكثيفة.
- لا تبنى Viewport Layout Index موازية داخل Flutter للمحرر.
- لا تبنى TextPainter Virtualization قبل قياس يثبت الحاجة.

**المخرج:** Live Preview أساسي دون اعتماد AST Dart أو ST إضافي.

**القبول:** تطابق Source/Rendered Syntax في Fixtures، تحديث سريع بعد تعديل موضعي، عدم تلف النص، وعدم وجود Widgets لكل Token.

## P11 — Callout وامتدادات Observant الأساسية
**الأولوية:** 11.

**الهدف:** تحويل Callout من نص Markdown ظاهر إلى بطاقة تحرير حقيقية داخل CodeMirror، مع إبقاء Markdown المصدر الوحيد وعدم كشف علامات البنية أثناء تحرير البطاقة.

### الوحدات الأربع

**P11.1 — Syntax Inventory وعقد المصدر**
- جرد الصيغ والأنواع وحالات العنوان والجسم والطي من كود Observant والاختبارات والـFixtures.
- اعتماد Blockquote/Paragraph في Lezer كأساس؛ لا تنشئ Grammar جديدة قبل إثبات فجوة لا تغطيها Markdown/GFM.
- توثيق نطاق المصدر، علامات الاقتباس لكل سطر، + و-، الصيغ الناقصة، الأنواع غير المعروفة، والتداخل.
- تثبيت Fixtures تقارن Lezer بعقد Markdown الحالي في Dart.

**P11.2 — بطاقة Callout وإخفاء علامات Markdown**
- عرض Blockquote المطابق كبطاقة واحدة متماسكة داخل EditorView، بشريط جانبي وأيقونة ولون حسب النوع والثيم.
- إخفاء > وعلامة [!TYPE] وعلامة الطي بصرياً داخل البطاقة حتى عندما يكون المؤشر أو التحديد داخلها.
- إبقاء النص والعنوان والجسم نصاً حقيقياً في المستند؛ Decorations وCSS طبقة عرض فقط.
- عدم استخدام Flutter TextField أو محرر متداخل أو AST/شجرة نص موازية، وعدم إنشاء Widget لكل Token.

**P11.3 — تحرير العنوان والجسم وتغيير النوع**
- الضغط على الأيقونة يفتح منتقي نوع؛ التغيير يحدّث Header المصدر في Transaction واحدة ويحافظ على العنوان والجسم والطي.
- الضغط على العنوان يضع المؤشر في نطاق العنوان؛ العنوان الفارغ له Placeholder لا يُخزّن كنص مصطنع.
- الضغط داخل الجسم يتيح كتابة النص مباشرة كسائر المحرر، مع Enter لأسطر وفقرات جديدة داخل Callout واستمرار علامات > آلياً.
- يدعم جسم البطاقة تنسيقات Markdown والقوائم والاقتباسات المتداخلة وفق ما تدعمه شجرة Lezer.
- كتابة Header Markdown صحيح ترقّي Blockquote تلقائياً إلى بطاقة دون أمر تحويل منفصل.

**P11.4 — الحذف الآمن، Fallback، التكامل والحفظ والقبول النهائي**
- الضغط المطوّل على البطاقة يحدد Source Range كاملاً ويعرض أمر حذف عائماً؛ تُلغى الإيماءة عند تحريك الإصبع أو بدء التمرير أو تغير موضع المؤشر، ولا يُعترض السياق الافتراضي خارج البطاقة.
- Backspace عند حد بداية البطاقة يحدد نطاق Callout أولاً؛ ضغطة ثانية فقط مع بقاء التحديد الدقيق تحذف البطاقة كاملة. الحذف Transaction واحدة قابلة لـUndo/Redo، مع الحفاظ على فواصل الكتل المجاورة.
- الأنواع المعروفة تستخدم ألواناً وأيقونات معتمدة؛ النوع غير المعروف يعرض بستايل محايد ولا يفقد اسمه.
- الصيغة الناقصة أو غير المطابقة تبقى Blockquote عادية بمصدر ظاهر وقابل للتحرير.
- Feature Flag مستقل لامتداد Callout؛ تعطيله يعرض مصدر Callout الخام كما هو دون تغيير المستند، مع بقاء محرر CodeMirror وMarkdown العادي.
- فشل Decorations أو تفاعلات Callout يعطل طبقة Callout وحدها ويفتح المصدر الخام؛ لا يعطل CodeMirror أو بقية الامتدادات.
- يمر المصدر نفسه عبر Bridge وHost Mirror وAutosave وNotesRepository إلى SQLite content_md. لا HTML دائم ولا AST/DOM مخزن ولا Bridge protocol أو Schema/Storage Migration.
- تشمل مصفوفة القبول Fixtures للأنواع والعناوين الفارغة وغير الفارغة والطي والأسطر المتعددة والتداخل والأنواع المجهولة والصيغ الناقصة، وإخفاء العلامات مع المؤشر والتحديد، وEnter/Backspace/الضغط المطوّل والحذف.
- تشمل الاختبارات RTL/LTR وIME وClipboard وUndo/Redo وVisibleRanges وعدم تكرار Decorations، وRound-trip من المصدر إلى التعديل ثم SQLite وإعادة الفتح، وFeature Flag OFF وفشل الامتداد.

**المخرج:** بطاقة Callout تفاعلية وقابلة للتحرير والحذف داخل CodeMirror، مع Fallback صريح ومصدر Markdown مطابق محفوظ دون فقد.

**القبول:** لا تظهر علامات Callout داخل البطاقة أثناء التحرير؛ النوع والعنوان والجسم قابلة للتحرير؛ Enter يواصل الكتابة داخل الجسم؛ الحذف ذو خطوتين بلوحة المفاتيح أو عبر أمر الضغط المطوّل؛ Undo/Redo وRound-trip وRTL/Fallback ناجحة.

**حالة التنفيذ والتحقق — 29 ديسمبر 2026:** أكد مالك المشروع اكتمال جميع وحدات P11، بما فيها P11.2، واجتياز القبول الميداني على الجهاز الفعلي. تُسجل نتيجة الجهاز بوصفها OWNER-CONFIRMED FIELD PASS، دون تعميمها على أجهزة/OEM أخرى. حُذف اختبار Widget المتذبذب الخاص بمسار Callout إلى SQLite بالكامل بطلب المالك، ولم يُترك معطلاً أو TODO؛ لذلك لا يُدّعى أنه اجتاز. اختبارات Notes/SQLite العامة وبقية اختبارات CodeMirror قائمة. **P11.1 وP11.2 وP11.3 وP11.4 — CLOSED؛ P11 — CLOSED.** يظل تفعيل CodeMirror كمحرر الإنتاج قراراً منفصلاً ضمن P15، وليس نتيجة تلقائية لإغلاق P11.

## P12 — Tables
**الأولوية:** 12.

### الوحدات

**P12.1 — Parser**
- استخدام GFM Table الموجود في Lezer إذا تطابق مع الصيغة المطلوبة.
- لا تنشأ Table Parser جديدة قبل إثبات فجوة محددة.
- اختبارات Alignment/Headerless Tables والحالات غير المكتملة.

**P12.2 — Rendering**
- عرض Header/Rows/Cells عبر Decorations وCSS/DOM.
- دعم اتجاه الخلية العربية والمختلط.
- الحفاظ على Source Range لكل جدول وخلية قابلة للتحديد.

**P12.3 — Editing**
- الإصدار الأول يحرر الجدول كمصدر Markdown داخل CodeMirror.
- Tab وEnter يمكن أن ينفذا Commands تنتقل بين الخلايا مع تعديل المصدر المنسق، بشرط اختبارها.
- لا تنشئ TextField لكل خلية ولا محرر Flutter متداخل.
- تحرير Grid متقدم يؤجل حتى توجد حاجة منتج مثبتة.

**P12.4 — Structural Safety**
- الحفاظ على الصفوف والمحاذاة عند إدراج أو حذف delimiter.
- عدم إسقاط نص الخلايا أو القيم غير المعروفة.
- فشل التحليل يعرض النص الخام.

**P12.5 — Performance**
- اختبارات جداول صغيرة وكبيرة وكثيفة.
- لا تضف Virtualization مخصصة قبل القياس.

**المخرج:** GFM Tables في المستند الموحد.

**القبول:** Round-trip من وإلى المصدر، إدراج وحذف وتنقل، العربية والمحاذاة، وعدم فقد الخلايا.

## P13 — Math
**الأولوية:** 13.

### الوحدات

**P13.1 — Syntax**
- جرد الصيغ Inline وBlock المعتمدة في مواصفة Observant.
- تحديد قواعد delimiters في Lezer Extension دون تعديل المصدر.

**P13.2 — Renderer ADR**
- اختيار KaTeX أو MathJax أو بديل محلي بعد مراجعة الترخيص والحجم والخطوط والدعم.
- لا CDN وقت التشغيل.
- لا يُحسم الاختيار من الاسم أو الشهرة؛ يبنى اختبار صغير قبل اعتماد المكتبة.

**P13.3 — Widget**
- Widget مخصص لـMath في CodeMirror DOM.
- عند وجود Caret أو تحديد داخل المصدر، يكون الانتقال إلى Source Editing واضحاً.
- لا يوجد Math Editor منفصل في الإصدار الأول.

**P13.4 — Cache/Async**
- Cache حسب المصدر ونسخة Renderer والثيم.
- النتيجة المتأخرة لا تطبق على Revision أحدث.
- إلغاء أو تجاهل العمل عند تغيير المصدر أو Dispose.

**P13.5 — Fallback**
- الصيغة غير الصالحة تعرض المصدر والخطأ دون إسقاط المحتوى.

**المخرج:** عرض Math محلي وآمن.

**القبول:** Inline/Block Fixtures، Unicode والرموز، مستندات طويلة، Cache invalidation، وفشل Renderer آمن.

## P14 — Mermaid
**الأولوية:** 14.

### الوحدات

**P14.1 — Scope**
- جرد أنواع المخططات المستعملة فعلياً في ملاحظات Observant.
- لا يفترض دعم كل أنواع Mermaid.

**P14.2 — Local Runtime**
- تضمين Mermaid محلياً ضمن Bundle.
- تحميل كسول عند وجود Mermaid فقط.
- فحص ترخيص وحجم الحزمة وسياسة CSP.

**P14.3 — Security**
- وضع Strict.
- منع HTML النشط وروابط الموارد الخارجية وعمليات Fetch غير المصرح بها.
- Sanitization لناتج SVG.
- حد أقصى لوقت الرسم وتعامل واضح مع المخططات الضخمة.

**P14.4 — Cache**
- مفتاح Cache يتضمن Source Hash وRenderer Version وTheme.
- إعادة الرسم فقط عند تغيير المصدر أو إعداد مؤثر.
- إلغاء/تجاهل نتائج Revision القديمة.

**P14.5 — Fallback**
- عند الخطأ يظهر النص الخام مع Diagnostics آمنة.
- لا يسقط المحرر ولا يتعطل فتح الملاحظة.

**المخرج:** Mermaid آمن يعمل دون شبكة.

**القبول:** Fixtures صغيرة وكبيرة، اختبار حقن غير آمن، وقت الرسم والذاكرة، Cache/Revision، وFallback.

## P15 — القبول والإطلاق وإزالة القديم
**الأولوية:** 15 — لا يبدأ الحذف قبل استقرار الإنتاج.

### الوحدات

**P15.1 — End-to-End Acceptance**
- Open/Edit/Undo/Redo/Save/Close/Reopen.
- Background/Resume/WebView Crash/Reload.
- Message Duplication/Gaps/Delay/Out-of-Order.
- Conflict and Revision Restore.
- Arabic/RTL/IME/Clipboard/Accessibility.
- كل Extensions مع بعضها ومع Markdown العادي.

**P15.2 — Performance Acceptance**
- مقارنة على نفس الجهاز والـFixtures مع TextField baseline.
- p50/p95 لزمن الجاهزية وسلاسة الكتابة والذاكرة.
- قياس بناء JS ووقت التحميل البارد والدافئ.
- قياس Bridge independently عن Input latency.
- لا تستخدم نتائج Runner بدل الجهاز.
- لا تنشئ Text Layout Virtualization دون قياس محدد يثبت أن Layout هو عنق الزجاجة.

**P15.3 — Gradual Rollout**
- هذه هي الحزمة التي تنقل CodeMirror من opt-in/QA إلى محرر الإنتاج تدريجياً؛ لا يحدث cutover في P12 أو P13 أو P14.
- Feature Flag رئيسي لاختيار CodeMirror أو TextField، مع Flags مستقلة للـCallout/Table/Math/Mermaid.
- اجتياز بوابات القبول الشامل والأداء والجهاز الفعلي قبل توسيع الإتاحة.
- Kill Switch واضح مع Rollback مجرّب إلى TextField.
- إطلاق داخلي ثم محدود ثم أوسع.
- سجلات Divergence وCrash وStale Result دون تسجيل محتوى الملاحظة.

**P15.4 — Rollback**
- الرجوع إلى محرر Markdown الحالي المبني على TextField.
- لا يعتمد الرجوع على Quill.
- لا تغيير في صيغة content_md أو Schema لمجرد تغيير المحرر.
- اختبار استعادة المستند من Mirror/Repository قبل إعلان نجاح التراجع.

**P15.5 — Legacy Removal Gate**
لا تحذف Quill قبل:
1. إثبات عدم وجود أي Route أو Call Site إنتاجي يستعمل NoteUnifiedEditor.
2. إثبات عدم وجود استيراد إنتاجي لـflutter_quill أو dart_quill_delta خارج ملفات Legacy المراد حذفها.
3. تحويل أو حذف الاختبارات التي تعتمد على NoteBlock/Quill.
4. التأكد من أن القراءة والمرفقات والمراجعات والتصدير لا تعتمد على NoteBlock القديم.
5. نجاح التحليل والاختبارات الكاملة وبناء المنصات المطلوبة.

بعد ذلك يمكن إزالة:
- flutter_quill وdart_quill_delta.
- note_unified_editor.dart.
- note_quill_embed_builders.dart.
- note_quill_document_codec.dart.
- note_document_codec.dart إذا لم يبق له مستهلك.
- نماذج NoteBlock/NoteDocument والواجهات والمحوّلات القديمة التي ثبت عدم وجود مستهلك لها.
- الاختبارات والملفات المساعدة الخاصة بالمسار المتقاعد.

لا تحذف NoteMarkdownEngine وNoteMarkdownAst وNoteMarkdownView أو خدمات المرفقات لمجرد إزالة Quill. لكل منها قرار مستقل مبني على المستهلكين الفعليين.

**المخرج:** إصدار CodeMirror تدريجي مستقر، ومسار رجوع مجرب، وقائمة Legacy حُذفت بعد فحص Dependency Graph.

**القبول النهائي:** CI أخضر، لا فقد بيانات غير مفسر، أداء ضمن الميزانية المتفق عليها، أجهزة فعلية ناجحة، جميع الخدمات متكافئة، وRollback مجرب.

---

# 9. خريطة الاعتماديات

    P01 Device Feasibility
             |
             v
    P02 Baseline / CI / ADR
             |
             v
    P03 WebView Host + Security
             |
             v
    P04 Bridge + Mirror
             |
             v
    P05 Core CodeMirror Editor
             |
             v
    P06 Mobile Input / Commands
             |
             v
    P07 Lifecycle / Recovery
             |
             v
    P08 Autosave / Repository
             |
             v
    P09 Observant Services
             |
             v
    P10 Lezer / Markdown / Decorations
             |
             v
    P11 Callout
             |
             v
    P12 Tables
             |
             v
    P13 Math
             |
             v
    P14 Mermaid
             |
             v
    P15 Acceptance / Rollout / Legacy Removal

اعتماديات متقاطعة:
- P08 يحتاج P04 وP07 كي يحصل على Mirror موثوق.
- P09 يحتاج P08 للمصدر المعتمد، لكنه لا يحتاج AST على كل حرف.
- P10 يحتاج P05 وP06، ولا يحتاج إنشاء ST مستقل.
- P11 وP12 يعتمدان على P10.
- P13 وP14 يعتمدان على P10 وP07 لتأمين Revision/Async handling.
- P15 يحتاج نجاح كل الحزم السابقة.

---

# 10. سجل حالة التنفيذ الحالي عند إعداد هذا المرجع

هذه حالة المستودع قبل تنفيذ أي من الحزم الخمس عشرة. وجود ملف أو اختبار لا يعني اكتمال الحزمة.

| الوحدة | الحالة المثبتة |
|---|---|
| Markdown Source Editor في Flutter | موجود ويستخدم TextField واحداً |
| Markdown Engine / AST / Renderer | مكتمل وفق تأكيد المالك وأدلة المستودع |
| المرحلة الثالثة واختبار الهاتف | Completed وفق تأكيد المالك؛ لا يُطلب تكراره |
| Markdown persistence / Autosave | توجد بنية Repository وCoordinator واختبارات للحفظ والنسخ |
| NoteMarkdownView | عارض قراءة موجود |
| NoteUnifiedEditor / Quill | Legacy code موجود؛ ليس هو سطح التحرير الرئيسي |
| CodeMirror WebView | Spike معزول |
| Bridge | Prototype محدود، وخمسة اختبارات ناجحة |
| WebView production host | لم يثبت بعد |
| CodeMirror Production Route | غير موجود |
| Mirror production/recovery | غير مكتمل |
| Lezer Decorations/Live Preview | غير مكتمل |
| Callout/Table/Math/Mermaid داخل CodeMirror | غير منفذ |
| Viewport Layout Index لـFlutter | لا يدخل في الخطة الجديدة |
| Full app end-to-end CodeMirror | غير مثبت |

## حالة الفرع وCI التي راجعتها

- الفرع: research/codemirror6-integration-architecture-20261219.
- HEAD: 8743c31aa575af238cbca4dd2f653a46c66801c0.
- PR #13: مفتوح وDraft وغير مدموج.
- Spike Validation run 50473721709: Success؛ بناء الحزمة وتحليل ملفات Spike وتشغيل الاختبارات الخمسة نجح.
- Consolidated Notes Validation run 50473721882: Failure في خطوة Dart formatting قبل التحليل والاختبارات الكاملة. سجل الفشل أشار إلى صياغة غير قابلة للتحليل في note_transfer_service.dart قرب الأسطر 553–556، ولذلك لم تعمل خطوة التحليل الكامل ولا الاختبارات الكاملة في ذلك الـRun.
- لا يعني نجاح Spike أن محرر الإنتاج تحول إلى CodeMirror.
- لا يعني فشل الـConsolidated Run أن Bridge tests فشلت.

**ملاحظة:** إعادة التحقق من HEAD والـRuns شرط عند بدء كل حزمة؛ الأرقام أعلاه سجل تاريخي لهذا التقرير وليست ضماناً لحالة الفرع في تاريخ لاحق.

---

# 11. الملفات الموجودة والمقترحة

## 11.1 الموجود الذي يُعاد استخدامه

    lib/features/notes/screens/note_markdown_editor_screen.dart
    lib/features/notes/data/note_markdown_autosave_coordinator.dart
    lib/features/notes/data/notes_repository.dart
    lib/features/notes/markdown/note_markdown_engine.dart
    lib/features/notes/markdown/note_markdown_ast.dart
    lib/features/notes/markdown/note_markdown_renderer.dart
    lib/features/notes/editor/note_markdown_document_codec.dart
    lib/features/notes/dev/codemirror6_bridge_protocol.dart
    lib/features/notes/dev/codemirror6_webview_spike.dart
    test/features/notes/editor/codemirror6_bridge_protocol_test.dart
    tool/codemirror6_spike/
    assets/codemirror6_spike/

## 11.2 الهيكل المقترح بعد فحص المسارات القائمة

    lib/features/notes/editor_host/
      note_editor_host.dart
      note_webview_editor_host.dart
      note_fake_editor_host.dart

    lib/features/notes/editor_bridge/
      note_editor_protocol.dart
      note_document_mirror.dart
      note_editor_session.dart
      note_editor_recovery.dart

    lib/features/notes/application/
      note_editor_repository_adapter.dart
      note_editor_services_adapter.dart

    tool/codemirror/
      package.json
      package-lock.json
      src/
        main.js
        editor/
        extensions/
        renderers/
        protocol/

    assets/codemirror/
      index.html
      generated/

    test/features/notes/editor/
      protocol/
      mirror/
      lifecycle/
      conformance/
      integration/

لا تنشأ هذه الملفات بأسماء جديدة إذا كان في الفرع ملف يقوم بالفعل بالعقد نفسه. افحص المسارات والمستهلكين أولاً، ثم وسّع الموجود أو أعد تسميته ضمن حزمة واضحة.

---

# 12. بوابات التسليم بين الحزم

| من | إلى | الدليل المطلوب |
|---|---|---|
| P01 | P02 | تقرير Go/Go بقيود/No-Go لأجهزة WebView |
| P02 | P03 | CI صالح وBaseline وقرارات المنصات والتبعيات |
| P03 | P04 | Host محلي آمن وFake Host |
| P04 | P05 | Protocol/Mirror/Property Tests ناجحة |
| P05 | P06 | EditorView فعلي بمصدر واحد |
| P06 | P07 | IME/Selection/Clipboard/Commands على أجهزة |
| P07 | P08 | Flush/Crash/Reload وRevision reconciliation |
| P08 | P09 | Round-trip للحفظ والتعارض والاستعادة |
| P09 | P10 | خدمات Observant وFixtures دلالية موثقة |
| P10 | P11 | Markdown/Lezer Decorations مستقرة |
| P11 | P12 | Callout ناجح ولا تراجع في اختباره |
| P12 | P13 | Table ناجح ولا تراجع في اختباره |
| P13 | P14 | Math ناجح وRenderer/Cache آمنان |
| P14 | P15 | كل Extensions تعمل معاً |
| P15 | الإزالة النهائية | إطلاق تدريجي وRollback وDependency Audit أخضر |

---

# 13. قواعد لا يجوز كسرها

1. CodeMirror هو سطح التحرير الوحيد أثناء الجلسة.
2. لا يوجد TextEditingController آخر يحتفظ بجسم Markdown بالتوازي أثناء تفعيل CodeMirror.
3. لا تمر كل ضغطة مفتاح عبر Round Trip حاجب إلى Flutter.
4. Lezer هو Syntax Tree الخاص بالمحرر؛ لا تنشئ ST موازية.
5. يبقى NoteMarkdownEngine للخدمات حتى إثبات التكافؤ الفعلي لكل مستهلك.
6. Markdown المصدر هو المخزن الدائم، لا HTML ولا DOM ولا Decorations.
7. لا يسمح برسالة قديمة أو من Session منتهية أن تستبدل النص الحالي.
8. لا يملك JavaScript صلاحية فتح مسار ملف أو تنفيذ HTML غير موثوق.
9. لا يتغير Schema لمجرد تبديل محرر النص.
10. لا يحذف Quill قبل إثبات خلو المسار الإنتاجي والاختبارات من مستهلكيه.
11. TextField الحالي هو مسار الرجوع المؤقت؛ Quill ليس مسار رجوع.
12. لا ينشأ Viewport/Render/Text Layout subsystem ثانٍ دون قياس يثبت أن CodeMirror لا يغطي الحالة المطلوبة.
13. لا تُعلن أي ضمانات عدم فقد بيانات قبل اختبار Crash يثبتها.
14. لا تُكرر اختبارات المرحلة الثالثة المكتملة دون عيب محدد يعيد فتحها.
15. كل حزمة لها Feature Flag أو وسيلة Rollback مناسبة وحد قبول موثق.

---

# 14. المراجع الفنية

- CodeMirror Markdown language package: https://code.haverbeke.berlin/codemirror/lang-markdown
- CodeMirror Markdown language npm package: https://www.npmjs.com/package/@codemirror/lang-markdown
- Lezer Markdown parser: https://code.haverbeke.berlin/lezer/markdown
- CodeMirror Reference: https://codemirror.net/docs/ref/
- CodeMirror Core Extensions: https://codemirror.net/docs/extensions/
- CodeMirror Language package example: https://codemirror.net/examples/lang-package/
- Flutter WebView: https://pub.dev/packages/webview_flutter

**ملاحظة مصدرية:** مستودعا GitHub القديمان لـcodemirror/lang-markdown وlezer-parser/markdown أُرشِفا بعد انتقال المشروعين إلى مستودعاتهما الحالية. يجب أن تشير مراجعات الحزم إلى الوجهة الحالية ونسخة npm المقفلة، لا إلى رابط GitHub القديم باعتباره مصدر التطوير النشط.

---

# 15. الخلاصة النهائية

القرار ليس «حذف Flutter والإبقاء على CodeMirror». القرار هو نقل وظيفة محرر النص الحي إلى CodeMirror، مع إبقاء Flutter مسؤولاً عن التطبيق والخدمات والملفات والحفظ والبيانات.

- لا حاجة إلى ST مستقل للمحرر؛ Lezer يغطي شجرة Syntax التزايدية.
- لا حاجة إلى Render Tree أو Viewport Layout Index موازٍ داخل Flutter لمساحة تحرير CodeMirror.
- لا نحذف NoteMarkdownEngine أو AST أو NoteMarkdownView حالياً؛ لها مسؤوليات خارج إدخال النص.
- لا نكرر بناء Table Parser؛ نبدأ بدعم GFM الموجود.
- Code Block يحتاج تلويناً وتحميلاً كسولاً للغات، لا محرراً متداخلاً.
- Math وMermaid يحتاجان Renderers محلية آمنة؛ CodeMirror لا يوفرهما من تلقاء نفسه.
- flutter_quill وdart_quill_delta وبقايا NoteBlock/Quill مرشحة للإزالة في الحزمة 15 بعد فحص Dependency Graph. ليست مسار الرجوع.
- TextField الحالي يبقى مؤقتاً كمسار رجوع حتى نجاح الإطلاق التدريجي.
- المرحلة الثالثة تبقى Completed ولا يعاد فتحها بسبب ملاحظة اختبار قديمة.
- أول عمل تنفيذي هو بوابة WebView/CodeMirror على جهاز فعلي، ثم تنظيف خط الأساس، وبعدها فقط يبدأ ربط الإنتاج.

**هذا التقرير هو الخطة المرجعية v3.0 ذات 15 حزمة.** أي تعديل لاحق يجب أن يسجل كإصدار جديد مع سبب التغيير ودليل المستودع أو الاختبار الذي استدعى التعديل.

---

# 16. قرار المالك بإغلاق P07 وتعديل نطاق اختبارات حدود العملية — 24 ديسمبر 2026
**القرار المعتمد:** إغلاق الحزمة P07 بقرار صريح من مالك المشروع، مع إخراج اختبارات Force Stop وCrash الخاصة بعملية Android قبل/بعد SQLite Commit من نطاق التسليم. هذا تعديل معتمد لنطاق القبول، وليس إعلان نجاح لهذه الاختبارات.

- أزيلت من التنفيذ اختبارات Force Stop قبل Commit وبعده، وCrash العملية قبل Commit وبعده، ومتحكم Android المستقل وتهيئته في CI وملفات QA الخاصة بها.
- لا تُسجل الحالات الأربع على أنها PASS؛ لم تُنفذ اختبارات Instrumentation في التشغيل المشار إليه. فشل التشغيل #51602881483 كان بسبب بقاء Android Emulator في حالة `device offline` قبل وصول الاختبارات إلى مرحلة التنفيذ.
- لا يشمل القرار تعطل WebView Renderer أو إعادة تحميل صفحة المحرر. يظل P07.2 واختبار Renderer QA المنفصل وسيناريوهات Reload وOutbox/ACK وSnapshot/Flush ضمن النطاق.
- يبقى تطبيق P07 QA ذي ARM32 متاحاً لاختبارات Repository/SQLite/Autosave وWebView Renderer اليدوية. أزيل فقط بناء x86_64 الخاص بالمحاكي وArtifact نتائج Instrumentation ومتحكمه.
- لا يتغير عقد البيانات: SQLite `note_pages.content_md` هو المصدر الدائم، وRPO يظل آخر Commit مكتمل عبر `NotesRepository.saveMarkdownContent`. لا تُضاف Journal ولا يتغير Schema.
- أزيلت نقاط حقن قتل العملية من `NotesRepository` وقناة Native الخاصة بها؛ لا تتغير معاملة الحفظ أو آلية الإنتاج.
- بعد هذا القرار تُعد بوابة P07 مغلقة ضمن النطاق المعدل، ويصبح اعتماد P08 مفتوحاً للبدء في طلب مستقل. هذا لا يعني أن P08 قد نُفذت.

تظل ملاحظات القبول اليدوي السابقة ونتائجها وحدودها محفوظة في سجل الإصدارات؛ ويُعد هذا القرار أحدث من أي عبارة تاريخية تفيد بأن Force Stop/Crash قبل أو بعد Commit ما زالت بوابة إلزامية.



---

## P11 closure update — 29 December 2026

- بناءً على تأكيد مالك المشروع، اجتازت اختبارات القبول الميداني الخاصة بـP11 على الجهاز الفعلي. يُسجل ذلك بوصفه **OWNER-CONFIRMED FIELD PASS**؛ ولا يُنسب إليه تحقق مستقل أو تغطية لأجهزة/OEM أخرى.
- مصفوفة إعادة الاختبار الميداني للأجهزة الإضافية: `docs/architecture/codemirror6-p11-device-acceptance-ar.md`.
- بناءً على طلب المالك، أزيل اختبار Widget واحد بالكامل من `test/features/notes/note_markdown_editor_screen_test.dart`: `persists accepted Callout Markdown through NotesRepository and reopens the exact SQLite source`. لم يُحوّل إلى `skip` أو `todo`؛ حُذف جسم الاختبار والبنية المساعدة المخصصة له.
- هذا القرار يزيل تأكيد SQLite round-trip الآلي المخصص لشاشة Callout. لا ندّعي أن هذا الاختبار اجتاز؛ وتظل اختبارات `NotesRepository` وSQLite العامة واختبارات Callout/CodeMirror الأخرى ضمن مجموعة الاختبارات.
- لم يتغير `content_md` أو مخطط SQLite أو `NotesRepository` أو ملكية النص الحي في CodeMirror/Lezer، ولم تُحذف مسارات Quill أو NoteMarkdownEngine أو AST أو NoteMarkdownView. يظل TextField مسار الرجوع.
- **P11 مغلقة بقبول ميداني مؤكد من المالك، مع توثيق صريح لإزالة اختبار SQLite Widget وعدم وجود إثبات آلي بديل مكافئ له.** لا يعني ذلك إغلاق P15 أو تفعيل CodeMirror افتراضياً.


## تحديث تنفيذ P12 — 30 ديسمبر 2026

**نطاق هذا التحديث:** تحسين بوابة قياس الأداء الميداني وسلامة سجل جلسة QA، دون تغيير ملكية النص أو بنية التخزين أو مسار الإنتاج.

- أصبحت قياسات WebView تكرر لكل Fixture على حدة: عينتا إحماء ثم تسع عينات مقاسة لكل حجم جدول.
- يعرض التقرير P50 وP95 وMax لكل Fixture ولكل من Preview وSource Reveal وParse/Probe؛ لا تُجمع أحجام الجداول المختلفة في توزيع إحصائي واحد.
- تُسجل عينات كل جولة، وعددها، وDOM node count، وDOM mutations، ووقت قراءة التخطيط.
- توصف performance.memory صراحةً بأنها قراءة لحظية اختيارية، وليست قياساً للذاكرة المحتفظ بها أو الذروة. وHost RSS يظل قياساً لعملية التطبيق المضيفة، لا لذاكرة WebView Renderer وحدها.
- يهيئ مدخل P12 المستقل NoteLogService قبل runApp، كما تنتظر شاشة QA التهيئة قبل بدء جلسة القياس. أضيف اختبار لتتابع sequence لأحداث الجلسة.

**حدود الإثبات:** نتائج الهاتف السابقة ذات 15/15 تظل قبولاً وظيفياً صالحاً للجولة القديمة، لكنها لا تحقق متطلب العينات التسع الجديد. كما لا يثبت CI وحده قيم الأداء على Android الفعلي.

**حالة P12:** Parser وRendering وEditing وStructural Safety اجتازت الجولة الوظيفية الميدانية التي قدمها المالك. تحديث P12.5 جاهز للتحقق الآلي وإعادة القياس الميداني. لا تسجل P12 مغلقة بالكامل حتى ينجح APK المبني من HEAD الجديد على الجهاز الفعلي، وتُرفق نتائجه الأربع مع تسع عينات لكل Fixture وسجل JSONL ذي Sequence فريد ومتزايد. لا يوقف ذلك بدء مراجعة P13 بعد اعتماد هذا التحديث، لكنه يمنع الادعاء بأن P12.5 اجتازت الجهاز الجديد قبل وصول النتيجة.


---

## P12 — قبول الجهاز وإغلاق الحزمة (30 ديسمبر 2026)

**القرار:** **P12 CLOSED — OWNER-REPORTED FIELD ACCEPTANCE PASS** على جهاز Android مرجعي واحد. إغلاق P12 يعني قبول تكامل GFM Tables ضمن نطاق الحزمة؛ ولا يعني تفعيل CodeMirror كمحرر إنتاج افتراضي أو قبول مصفوفة أجهزة متعددة.

### أدلة الجولة الميدانية

- تقرير القبول: `codemirror-p12-table-acceptance-report-1798630583879675.json`؛ `supported=true` و`passed=true`، مع **15/15 حالة PASS** و0 حالات فاشلة.
- سجل الأحداث: `notes-debug(7).jsonl`؛ خمسة أحداث متتابعة بأرقام Sequence من 1 إلى 5، بلا تكرار أو فجوة، وبترتيب زمني متزايد.
- استُعيد نص المستند حرفياً بعد الاختبارات (`source_restored_exactly=true`)، ولم تسجل التشخيصات Runtime Errors أو Editor Extension Exceptions.
- عند المؤشر خارج الجدول: 35 Decoration، و4 صفوف، و11 خلية في DOM. عند وضع المؤشر داخل الجدول: يكشف المحرر Markdown الخام ليصبح قابلاً للتحرير؛ لذلك تصبح زخارف الصفوف/الخلايا الجدولية صفراً. هذا **Source Reveal مقصود** ومغطى باختبار `reveals raw GFM table source while the caret or selection is inside it`، وليس فقداناً لشجرة Lezer أو خللاً في الرسم. عند مغادرة الجدول تعود زخارف العرض الجدولي.

### قياسات WebView على الجهاز

جولتا الإحماء مستبعدتان، ولكل Fixture تسع عينات مقاسة مستقلة. القيم بالميلي ثانية، وبترتيب P50/P95:

| Fixture | Parse/Probe | Preview frame | Source Reveal frame |
|---|---:|---:|---:|
| Small (4×3) | 77.2 / 107.5 | 39.3 / 41.9 | 29.6 / 33.1 |
| Medium (40×8) | 65.0 / 74.8 | 29.3 / 42.3 | 19.2 / 21.3 |
| Large (1000×8) | 60.8 / 69.0 | 28.8 / 40.1 | 19.7 / 21.5 |
| Dense (250×48) | 173.3 / 182.2 | 105.7 / 106.7 | 58.5 / 60.0 |

توقيت Preview وSource Reveal هو من Dispatch تغيير التحديد إلى إطار `requestAnimationFrame` التالي؛ لا يمثل Paint وحده أو زمن ضغطة المفتاح إلى ظهور الحرف. وقراءة Heap البالغة 10,000,000 bytes هي عينة `performance.memory` لحظية اختيارية، وليست Retained/Peak Heap ولا إثباتاً لغياب التسرب. قراءة Host RSS عند جاهزية المحرر كانت 386,596,864 bytes، ولا تمثل ذاكرة WebView Renderer وحده.

### حدود قابلية إعادة الإنتاج

يتضمن التقرير Viewport `320×667@2.25`، ووضع `qa_debug`، وProtocol Version 1، وبصمة CodeMirror `180cc0a2d536bc86e771e006`. لكنه **لا يسجل داخل التقرير** طراز الهاتف أو إصدار Android أو إصدار WebView أو لوحة المفاتيح. توجد في سجل الاختبارات الأقدم بيانات لجهاز مرجعي، لكن لا يثبت ملف P12 نفسه أن الجولة الحالية أُجريت على الجهاز/البيئة ذاتها؛ لذلك لا نعمم النتيجة على أجهزة أخرى.

### الانتقال

- **P12.1–P12.4: PASS.**
- **P12.5: FIELD MEASUREMENTS PASS** للعينة الميدانية المرفقة، مع فجوة توثيق بيئة التشغيل أعلاه.
- **P12: CLOSED** بقبول المالك للجولة الميدانية؛ لا يوجد عيب Decorations مطلوب إصلاحه قبل الانتقال إلى P13.
- ينتقل التنفيذ بعد ذلك إلى **P13 — Math**. ولا يحدث التحول إلى CodeMirror كمحرر الإنتاج الافتراضي في P13؛ ذلك مشروط ببوابات P15 والإطلاق التدريجي، مع بقاء TextField مسار الرجوع.


---

## P12.6 — تجربة تحرير خلايا الجدول المرئية (30 ديسمبر 2026)

**قرار تجربة الاستخدام:** بناءً على تأكيد مالك المشروع، يُستبدل سلوك كشف مصدر Markdown السابق عند دخول المؤشر إلى الجدول بسلوك تحرير الخلايا داخل الجدول المرئي. يبقى الجدول معروضاً كشبكة صفوف وخلايا عند تحريك المؤشر أو تحديد نص داخله؛ ولا تظهر فواصل الأنابيب `|` أو صف المحاذاة أو علامات Markdown المضمنة أثناء تحرير خلية.

### حدود التنفيذ
- يبقى CodeMirror 6 محرراً واحداً ومالكاً وحيداً للنص الحي؛ Lezer يحدد بنية GFM وحدود المصدر، وتبقى Decorations وCSS Grid طبقة عرض فوق مواضع Markdown الأصلية.
- ضغطة واحدة على صف مرئي تُحوّل العمود المرئي إلى نطاق الخلية المصدرية المقابل، وتنقل المؤشر إلى الموضع الصحيح داخل الخلية نفسها. يشمل ذلك الخلية الفارغة والصف الذي حذف حقولاً نهائية، واتجاه RTL، والأنابيب المهروبة والنص Unicode.
- يستمر إخفاء الفواصل البنيوية وعلامات Markdown المضمنة في خلايا الجدول حتى عندما يكون المؤشر داخلها؛ ويظل سلوك إظهار المصدر للمحددات المضمنة خارج الجداول كما هو.
- لا تُنشأ TextField أو محررات فرعية لكل خلية، ولا تتغير صيغة Markdown أو `content_md` أو SQLite schema أو Bridge protocol أو ملكية المستند.
- **لا يضاف وضع تحرير مصدر Markdown.** كما لا يضاف في هذه الوحدة محرر هيكلي متكامل أو واجهة جديدة لإضافة/حذف الصفوف والأعمدة؛ يُؤجل ذلك إلى مرحلة تجربة تحرير CodeMirror الكاملة. تبقى أوامر لوحة المفاتيح الموجودة مسبقاً خارج نطاق هذا التغيير.

### القبول
أضيفت اختبارات آلية لاستمرار زخارف الجدول أثناء المؤشر/التحديد، وإخفاء فواصل Markdown داخل الخلايا، وربط النقر بالخلايا الفارغة وRTL والأنابيب المهروبة وحدود UTF-16، والتحرير ثم التراجع/الإعادة دون تغيير مصدر التخزين. اختبار WebView/Android على جهاز فعلي مطلوب للتحقق من اللمس الفعلي ولوحة المفاتيح وIME العربي/الإنجليزي. لا يُعد نجاح Node أو CI أو بناء APK وحده قبولاً ميدانياً.

**الحالة عند اعتماد هذا التغيير:** تغيير UX جديد ضمن P12.6؛ قبول الجهاز الفعلي ينتظر إعادة التحقق على APK الناتج عن هذا التنفيذ. نتائج P12 وP12.5 القديمة تظل سجلاً تاريخياً لسلوك Source Reveal السابق ولا تُعاد تسميتها كقياس لتجربة التحرير الجديدة.

## P13 — قرار إغلاق الحزمة (31 ديسمبر 2026)

**P13 CLOSED — SPIKE IMPLEMENTATION AND AUTOMATED ACCEPTANCE PASS. P14 UNBLOCKED.**

أُغلقت P13.1–P13.5 ضمن CodeMirror Spike. أضيف اختبار تكامل Math داخل Callout وGFM Table مع إثبات بقاء المصدر حرفياً. تقرير الإغلاق: `docs/architecture/codemirror6-p13-closure-ar.md`.

Math fences المسماة `math/latex/tex/katex` تبقى Code Fences خاماً حسب عقد P13.1؛ لا تفسر محتوياتها كمعادلات.

KaTeX 0.19.4 معتمد داخل Spike فقط، لا كقرار إنتاج نهائي. لا تغيير في Flutter Reader أو `flutter_math_fork` أو Bridge أو `content_md`/SQLite أو TextField fallback. قبول TalkBack/IME/Clipboard وأداء WebView على جهاز فعلي يبقى ضمن P15. لا يجيز P13 تفعيل CodeMirror افتراضياً أو إزالة المكونات القديمة.
**التحقق النهائي على Code HEAD `8d4ab4de5997b54363e521cf7e092916a19af207`:** CodeMirror #52910482669 — 336 Node tests، 0 failures؛ Notes consolidated #52910482687 — Flutter analyze و791 اختباراً؛ Android APK #52910482672 — ARM32 Release وQA APKs ورفع Artifacts. Workflows الخاصة بالـPR كلها Success؛ Telegram skipped بشرط Workflow. Artifacts: Release `18308485765`، P12 QA `18308445318`، Renderer QA `18308255444`، P07 QA `18308110756`، Feature Flag QA `18307751510`، TextField baseline `18307651744`. أُلغيت نسخ Push المكررة بسبب concurrency، وليست إخفاقات.
