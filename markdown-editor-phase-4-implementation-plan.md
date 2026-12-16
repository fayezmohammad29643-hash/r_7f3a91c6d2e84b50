# Markdown Editor — Phase 4
## المخطط التنفيذي الشامل

**الغرض:** تحويل عناصر Markdown المتقدمة إلى عناصر تفاعلية قابلة للتحرير داخل المحرر، مع الحفاظ على Markdown Source بوصفه مصدر الحقيقة الوحيد، واستخدام Document Controller وTransactions الموجودين في المشروع.

---

# 1. الهدف العام

تغطي المرحلة الرابعة المسؤوليات التالية:

1. Tables — الجداول.
2. Links & Navigation — الروابط والتنقل.
3. Callouts — صناديق التنبيه والملاحظات.
4. Math / LaTeX — المعادلات الرياضية.
5. Mermaid — المخططات والرسوم البيانية.
6. Code Blocks — كتل الأكواد.

الهدف ليس جعل العناصر قابلة للنقر فقط، بل توفير دورة تحرير كاملة تشمل التعديل، والتحقق، والتراجع والإعادة، والحفظ، وإعادة الفتح.

يجب الحفاظ على وظائف المراحل السابقة، بما فيها:

- Document State وEditing Transactions.
- AST وIncremental Parsing.
- Live Preview وPosition Mapping.
- Selection وComposing Range وIME.
- Undo / Redo.
- Autosave وPersistence.
- Search وNavigation.
- Toggle Blocks وAttachments.

---

# 2. القواعد المعمارية الإلزامية

تسري هذه القواعد على جميع الحزم.

## 2.1 Markdown Source هو مصدر الحقيقة

- يجب أن يبقى Markdown Source المرجع النهائي للمحتوى.
- يجوز إنشاء Models وControllers مساعدة، بشرط أن تكون مشتقة من المستند الأصلي.
- لا يجوز الاحتفاظ بنسخة مستقلة من محتوى العنصر داخل Widget واعتبارها المصدر الحقيقي.
- يجب أن تعود جميع التعديلات إلى Markdown Source.

## 2.2 جميع التعديلات عبر Transactions

كل تعديل للمستند يجب أن يمر عبر `NoteMarkdownDocumentController` وآلية `NoteEditTransaction` الموجودة فعليًا في المشروع.

يجب الحفاظ على:

- Expected Revision.
- Source Range.
- Selection.
- AST.
- Position Map.
- Decorations.
- Undo / Redo.
- Dirty State.
- Autosave.

ممنوع تعديل المصدر مباشرة من Widgets أو تجاوز آلية المعاملات.

## 2.3 التحقق من Revision وSource Range

قبل كل تعديل:

1. تحقق من أن Revision ما زال صالحًا.
2. تحقق من أن العنصر ما زال موجودًا.
3. تحقق من أن Source Range يشير إلى العنصر الصحيح.
4. تحقق من عدم تعارض العملية مع تعديل أحدث.
5. تحقق من أن الاستبدال لا يتجاوز حدود العنصر.

إذا فشل التحقق، ألغِ العملية أو أعد تحديد النطاق بطريقة آمنة. لا تستخدم نطاقًا قديمًا بصمت.

## 2.4 Selection وIME وUnicode

يجب المحافظة على:

- العربية وRTL.
- النص المختلط عربي/إنجليزي.
- Unicode وEmoji.
- Extended Grapheme Clusters.
- UTF-16 offsets.
- Android IME.
- Composing Range.

يجب ألا تؤدي إعادة بناء الواجهة إلى فقدان المؤشر أو إلغاء الكتابة الجارية دون سبب.

## 2.5 لا تنشئ محررات مستقلة

العناصر التفاعلية واجهات متخصصة داخل المحرر الأساسي، وليست محررات Markdown منفصلة. يجب أن تستخدم Document Controller ودورة حياة المستند نفسيهما.

## 2.6 المحافظة على المصدر الأصلي

حافظ على المسافات والأسطر والحدود والخصائص واللغة وعلامات Markdown والنصوص غير المدعومة. إذا تعذر تفسير صيغة بأمان، احتفظ بالمصدر الأصلي بدل إصلاحه تلقائيًا.

---

# 3. التقسيم التنفيذي

يتكون المخطط من حزمة تأسيس مشتركة، ثم حزم المسؤوليات الست، ثم حزم التكامل والتحقق النهائي.

| المسؤولية | الحزم | النتيجة |
|---|---:|---|
| الأساس المشترك | 0.1–0.2 | عقود وبنية موحدة للعناصر التفاعلية |
| الجداول | 1.1–1.3 | تحرير جداول Markdown |
| الروابط والتنقل | 2.1–2.2 | حل الروابط والتنقل الآمن |
| Callouts | 3.1–3.2 | تحرير صناديق التنبيه |
| Math / LaTeX | 4.1–4.2 | تحرير المعادلات وتشخيص الأخطاء |
| Mermaid | 5.1–5.3 | تحرير المخططات ومعاينة آمنة |
| Code Blocks | 6.1–6.2 | تحرير الأكواد والمحافظة على صياغتها |
| التكامل النهائي | 7.1–7.2 | اختبارات شاملة وجاهزية الإصدار |

**الترتيب:** 0.1 ← 0.2 ← الجداول ← الروابط ← Callouts ← Math ← Mermaid ← Code Blocks ← التكامل النهائي.

---

# 4. الحزمة 0 — Interactive Elements Foundation

## 0.1 — Architecture Audit & Contracts

### الهدف

فحص البنية الحالية وتحديد عقود التكامل قبل تنفيذ أي عنصر تفاعلي.

### الملفات التي يجب فحصها

افحص أولًا البنية الفعلية داخل:

`lib/features/notes/markdown/`

وبالأخص، إذا كانت موجودة:

- `note_markdown_ast.dart`
- `note_markdown_ast_metadata.dart`
- `note_markdown_engine.dart`
- `note_markdown_renderer.dart`
- `editor/note_markdown_document_controller.dart`
- `editor/note_markdown_live_editor.dart`
- `editor/note_markdown_live_preview_projection.dart`
- `editor/note_markdown_position_map.dart`

افحص أيضًا الاختبارات، وخدمات الحفظ والتنقل، والقرارات المعمارية ذات الصلة.

### المهام

1. رسم مسار Markdown Source إلى AST ثم Renderer.
2. تحديد طريقة استقبال تعديلات المستخدم.
3. تحديد واجهات Transactions الموجودة فعليًا.
4. تحديد طريقة الاستبدال النصي داخل Source Range.
5. تحديد كيفية إعادة حساب Position Map.
6. تحديد آلية إعادة استخدام AST.
7. تحديد التعامل مع Revision Mismatch.
8. تحديد تكامل Live Editor مع العناصر التفاعلية.
9. تحديد كيفية المحافظة على Selection بعد التعديل.
10. تحديد الثغرات التي تمنع التنفيذ الآمن.
11. فحص Undo / Redo وAutosave وPersistence.
12. فحص Navigation وReferences وHeading Slugs.
13. فحص أمان Mermaid وسياسات فتح الروابط.

### المخرجات

`docs/architecture/markdown-editor-phase-4-architecture.md`

يجب أن يحتوي على:

- Architecture Overview.
- Existing Components.
- Missing Components.
- Data Flow.
- Editing Flow.
- Transaction Contract.
- Selection Contract.
- Error Handling Contract.
- Security Requirements.
- Testing Requirements.
- الملفات المتوقع تعديلها لكل مسؤولية.

### شروط القبول

- لا تُفترض واجهة API قبل فحصها.
- لا يتغير سلوك المحرر في هذه الحزمة.
- توثّق نقاط التكامل الفعلية.
- توثّق القيود والمخاطر والقرارات المفتوحة.

## 0.2 — Shared Interactive Editing Infrastructure

### الهدف

إنشاء بنية مشتركة تستخدمها العناصر التفاعلية بدل تكرار منطق التحرير.

### المسؤوليات

1. تحديد العنصر النشط.
2. التحقق من Revision.
3. التحقق من Source Range.
4. بدء جلسة تحرير عند الحاجة.
5. بناء محتوى الاستبدال.
6. تنفيذ Transaction.
7. التعامل مع نجاح أو فشل المعاملة.
8. إلغاء العمليات غير الصالحة.
9. المحافظة على Selection.
10. تحديث حالة العنصر بعد التعديل.

### بنية ملفات مقترحة

```text
lib/features/notes/markdown/interactive/
  core/
    note_markdown_interactive_element.dart
    note_markdown_interactive_session.dart
    note_markdown_interactive_edit_result.dart
    note_markdown_interactive_error.dart
    note_markdown_interactive_helpers.dart
```

الأسماء تنظيمية مقترحة فقط. أعد استخدام الموجود، ولا تنشئ طبقات مكررة.

### دورة التحرير

```text
User Interaction
      |
      v
Resolve AST Element
      |
      v
Validate Revision
      |
      v
Validate Source Range
      |
      v
Build Markdown Replacement
      |
      v
Create Edit Transaction
      |
      v
Apply Transaction
      |
      v
Update AST / Position Map
      |
      v
Restore Selection
      |
      v
Refresh Interactive Element
      |
      v
Autosave
```

### شروط القبول

- لا يوجد تعديل مباشر للمصدر من Widgets.
- جميع العناصر تعيد استخدام البنية المشتركة.
- لا توجد آلية Undo / Redo منفصلة لكل عنصر.
- Revision Mismatch يعالج صراحة.
- توجد اختبارات للنجاح والتعارض وفشل المعاملة.

---

# 5. المسؤولية الأولى — Interactive Tables

الجداول هي أول مسؤولية تنفيذية؛ لأنها تختبر العناصر المركبة والخلايا والنطاقات النصية وتغيير البنية.

## 1.1 — Table AST & Source Mapping

### الهدف

فهم بنية جدول Markdown وربط كل خلية بموقعها الدقيق في المصدر.

### المهام

1. فحص تمثيل Table وTable Row وTable Cell في AST.
2. تحديد Source Range للجدول والصف والخلية.
3. تحديد العلاقة بين الصفوف والأعمدة والخلايا.
4. استخراج نص الخلية الأصلي.
5. التعرف على Header Row.
6. تحليل Separator Row.
7. تحليل Column Alignment.
8. التعامل مع الخلايا الفارغة والصفوف غير المكتملة.
9. التعامل مع المسافات حول الخلايا.
10. اكتشاف الجداول غير الصالحة.
11. الاحتفاظ بالمصدر الأصلي عند فشل التحليل.

### حالات يجب اختبارها

- نص عربي وRTL.
- روابط وInline Code داخل الخلايا.
- رموز Markdown.
- محرف `|` المهرب داخل الخلية.
- خلايا فارغة ومسافات إضافية.
- صفوف ذات عدد خلايا غير متوقع.
- محتوى طويل ومتعدد اللغات.

لا تستخدم `split('|')` وحدها لتحليل الجدول. اتبع قواعد Markdown التي يدعمها محرك المشروع فعليًا.

### ملفات مقترحة

```text
interactive/tables/
  note_markdown_table_model.dart
  note_markdown_table_parser.dart
  note_markdown_table_source_map.dart
```

### الاختبارات وشروط القبول

- تحليل صحيح للجدول والصفوف والخلايا.
- Source Range صحيح لكل خلية.
- عدم فقدان المحتوى الأصلي.
- تغطية الحالات الخاصة المذكورة.
- الاحتفاظ بالمصدر غير المدعوم دون إفساده.

## 1.2 — Editable Table UI & Operations

### الهدف

تحويل الجدول من عنصر عرض إلى عنصر يمكن تحرير خلاياه وبنيته.

### واجهة المستخدم

مكوّن متخصص مثل `NoteMarkdownEditableTable` مدمج داخل Live Editor، وليس محررًا مستقلًا.

### تحرير الخلايا

- الضغط على خلية للدخول إلى وضع التحرير.
- عرض محتوى الخلية.
- تعديل النص وحفظه عبر Transaction.
- إلغاء التعديل دون تغيير المستند.
- الانتقال إلى الخلية التالية والسابقة.
- دعم Tab وShift+Tab.
- المحافظة على Selection عند التنقل.

### إدارة الصفوف

- إضافة صف.
- حذف صف.
- إضافة صف قبل أو بعد الصف المحدد.
- المحافظة على بنية جدول صالحة.
- التعامل الواضح مع محاولة حذف آخر صف أو آخر بنية لازمة.

### إدارة الأعمدة

- إضافة عمود.
- حذف عمود.
- تعديل محاذاة العمود.
- المحافظة على عدد الخلايا في الصفوف.
- تحديث Separator Row بصورة صحيحة.

### حالات خاصة

- خلية أو صف فارغ.
- جدول بعمود واحد أو صف واحد.
- محتوى طويل.
- نص عربي وRTL.
- إعادة بناء الواجهة أثناء التحرير.

### ملفات مقترحة

```text
interactive/tables/
  note_markdown_editable_table.dart
  note_markdown_table_controller.dart
  note_markdown_table_operations.dart
  note_markdown_table_cell_editor.dart
```

### شروط القبول

- كل عملية تعدل Markdown عبر Transactions.
- لا يوجد مصدر بيانات مستقل للجدول.
- كل تغيير قابل للتراجع والإعادة.
- لا تتلف الخلايا المجاورة.
- لا تتغير المحاذاة دون طلب.
- لا يتغير محتوى غير مستهدف.
- لا يفقد المستخدم Selection بصورة غير مبررة.

## 1.3 — Table Serialization, Undo/Redo & Regression

### الهدف

ضمان أن تعديلات الجدول تنتج Markdown صحيحًا وتحافظ على بقية المستند.

### المهام

1. إنشاء Serializer للجدول.
2. المحافظة على محتوى الخلايا.
3. المحافظة على محاذاة الأعمدة.
4. معالجة `|` داخل الخلايا وفق قواعد الصياغة المدعومة.
5. معالجة الأسطر الجديدة وفق الصيغة التي يدعمها المشروع.
6. المحافظة على عدد الأعمدة وHeader وSeparator.
7. دمج Serializer مع Transactions.
8. اختبار Undo / Redo لكل عملية.
9. اختبار الحفظ وإعادة الفتح.
10. اختبار التعديل المتكرر.
11. اختبار الجداول داخل مستند طويل.
12. اختبار عدم تلف العناصر المجاورة.

### سيناريو القبول

1. افتح مستندًا يحتوي على جدول.
2. عدّل خلية.
3. أضف صفًا واحذف صفًا.
4. أضف عمودًا.
5. غيّر المحاذاة.
6. نفّذ Undo عدة مرات ثم Redo.
7. احفظ المستند وأغلقه وأعد فتحه.
8. قارن Markdown Source بالنتيجة المتوقعة.

لا تعتبر الجداول مكتملة إذا كانت الخلايا قابلة للتحرير بصريًا لكن المصدر لا يعكس التغييرات بصورة صحيحة.

---

# 6. المسؤولية الثانية — Links & Navigation

يجب فحص فجوة التكامل المعروفة: دعم Renderer لـ `onOpenReference` لا يعني أن Live Editor يمرر callback فعليًا. تحقق من الحالة الحالية قبل التعديل.

## 2.1 — Link Resolution & Navigation Architecture

### الهدف

إنشاء خدمة موحدة لفهم الروابط وتحديد الوجهة المطلوبة.

### أنواع الروابط

- External Links، مثل `[OpenAI](https://openai.com)`.
- Internal Note Links وفق صيغة المشروع.
- Heading Links، مثل `[Introduction](#introduction)`.
- Block References إذا كانت مدعومة.
- Wiki Links، مثل `[[My Note]]`.

### المهام

1. فحص أنواع الروابط في AST.
2. فحص آلية حل أسماء الملاحظات.
3. فحص Heading Slugs.
4. فحص Block IDs إن وجدت.
5. إنشاء Resolver موحد أو إعادة استخدام الموجود.
6. إنشاء Navigation Service أو دمج الخدمة الحالية.
7. ربط Renderer بخدمة التنقل.
8. تمرير `onOpenReference` عبر الطبقات المطلوبة.
9. تحديد سلوك الروابط غير المحلولة والمعطوبة.
10. تحديد سلوك الروابط إلى ملاحظات محذوفة.

### الأمان

- تحقق من URI قبل فتحه.
- اسمح بالبروتوكولات المعتمدة صراحة.
- استخدم HTTP وHTTPS للروابط الخارجية وفق سياسة التطبيق.
- امنع البروتوكولات الخطرة أو غير المدعومة.
- لا تنفذ JavaScript أو محتوى نشطًا.
- لا تتجاوز سياسة الأمان الحالية.

### ملفات مقترحة

```text
interactive/links/
  note_markdown_link_resolver.dart
  note_markdown_navigation_service.dart
  note_markdown_link_handler.dart
  note_markdown_link_target.dart
```

### شروط القبول

- لكل نوع رابط مدعوم مسار حل واضح.
- لا توجد آليات فتح مكررة داخل Widgets.
- الروابط غير الآمنة لا تُفتح.
- الروابط الداخلية لا تعامل كروابط خارجية.
- لا تتغير سياسة Heading Slugs بصمت.

## 2.2 — Live Link Interaction & Navigation Integration

### الهدف

ربط الروابط بالمحرر الفعلي وتنفيذ تجربة التنقل.

### المهام

1. تمرير `onOpenReference` من Renderer إلى Live Editor.
2. توجيه الأحداث إلى Navigation Service.
3. فتح الروابط الخارجية والداخلية.
4. الانتقال إلى Heading داخل المستند.
5. دعم Block Reference إن كان مدعومًا.
6. إظهار حالة الرابط غير المحلول أو غير الصالح.
7. المحافظة على حالة المحرر عند العودة من ملاحظة أخرى.
8. المحافظة على Selection عند الحاجة.
9. دعم لوحة المفاتيح وإمكانية الوصول.
10. اختبار الروابط داخل العناصر الأخرى وفق قواعد كل عنصر.

### شروط القبول

- الضغط على الرابط يؤدي إلى الوجهة الصحيحة.
- الرابط غير الصالح لا يسبب انهيار التطبيق.
- الروابط داخل Code Blocks لا تصبح نشطة.
- لا تختلط روابط Markdown بروابط المرفقات.
- فتح الرابط لا يعدل Markdown ولا يؤثر في Undo / Redo.

---

# 7. المسؤولية الثالثة — Interactive Callouts

## 3.1 — Callout Parsing & Source-Aware Editing

### الهدف

تحرير Callout مع الحفاظ على صيغته الأصلية.

مثال:

```markdown
> [!NOTE]
> This is a note.
> It contains multiple lines.
```

### المهام

1. فحص تمثيل Callout الحالي في AST.
2. تحديد Source Range للعنصر والعنوان والمحتوى.
3. تحديد بنية الاقتباس والأسطر.
4. التعامل مع محتوى فارغ ومتعدد الأسطر.
5. التعامل مع Markdown داخل Callout.
6. التعامل مع العناصر المتداخلة إذا كانت مدعومة.
7. المحافظة على نوع Callout.
8. الاحتفاظ بالنص غير المدعوم.
9. إنشاء طريقة آمنة لتحديث العنوان والمحتوى.

### ملفات مقترحة

```text
interactive/callouts/
  note_markdown_callout_model.dart
  note_markdown_callout_controller.dart
  note_markdown_callout_serializer.dart
```

### شروط القبول

يمكن تعديل العنوان أو المحتوى دون إفساد علامات الاقتباس أو حدود العنصر أو Markdown الداخلي.

## 3.2 — Editable Callout UI & Transactions

### الهدف

توفير تجربة تحرير Callout داخل المحرر.

### الوظائف

- تحرير العنوان.
- تغيير النوع إذا كان مدعومًا.
- تحرير المحتوى متعدد الأسطر.
- إضافة وحذف أسطر.
- المحافظة على Markdown الداخلي.
- عرض Preview.
- وضع تحرير المصدر عند الحاجة.
- إلغاء التعديل أو اعتماده عبر Transaction.

### حالات الواجهة

- Preview Mode.
- Editing Title.
- Editing Content.
- Source Editing عند الحاجة.

### الاختبارات

- تعديل العنوان والنوع والمحتوى.
- حذف المحتوى وإضافة أسطر.
- إدراج Markdown داخل Callout.
- Undo / Redo.
- حفظ وإعادة فتح.
- العربية وRTL.
- عدم ابتلاع محتوى العنصر التالي.

---

# 8. المسؤولية الرابعة — Math / LaTeX

## 4.1 — Math Source Editing & Diagnostics

### الهدف

تحرير المعادلات مع الحفاظ على المصدر الأصلي والـ delimiters.

مثال Inline:

```markdown
The result is $x^2 + y^2 = z^2$.
```

مثال Block:

```markdown
$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$
```

### المهام

1. فحص طريقة تحليل Math الحالية.
2. التمييز بين Inline Math وBlock Math.
3. تحديد Source Range.
4. المحافظة على Delimiters.
5. استخراج LaTeX Source.
6. التحقق من delimiters.
7. إنشاء Math Editor Model.
8. إنشاء Math Diagnostic Model.
9. التعامل مع الأخطاء النحوية والمعادلات الفارغة والرموز غير المدعومة.
10. الاحتفاظ بالمصدر الأصلي عند فشل المعاينة.

### التشخيص

بحسب ما توفره مكتبة العرض:

- نوع الخطأ.
- وصف مفهوم.
- موضع الخطأ إن أمكن.
- مصدر المعادلة.
- إمكانية عرض المصدر الأصلي.
- إعادة المحاولة بعد التعديل.

لا تدّعِ دقة موقع الخطأ إذا كانت المكتبة لا توفرها.

### ملفات مقترحة

```text
interactive/math/
  note_markdown_math_model.dart
  note_markdown_math_editor_controller.dart
  note_markdown_math_diagnostic.dart
  note_markdown_math_validator.dart
```

## 4.2 — Interactive Math UI & Rendering States

### الهدف

توفير تجربة تحرير وعرض واضحة للمعادلات.

### الحالات

- Preview.
- Editing.
- Valid.
- Invalid.
- Empty.
- Unsupported.

### الوظائف

- عرض المعادلة.
- فتح وضع التحرير.
- تعديل LaTeX.
- تحديث Preview.
- إظهار الأخطاء.
- إظهار المصدر الأصلي.
- اعتماد التعديل أو إلغاؤه.
- التحويل بين Inline وBlock فقط إذا كان مدعومًا ومحددًا بوضوح.

### قواعد

- لا تحذف معادلة بسبب فشل Renderer.
- لا تستبدل المصدر بنص فارغ عند وجود خطأ.
- لا تنفذ Auto-Correction صامتًا.
- نجاح المعاينة وحده لا يثبت صحة المحتوى.
- يجب أن يظل مصدر LaTeX قابلًا للاسترجاع.

### الاختبارات

Inline وBlock، المعادلات الطويلة، الرموز الخاصة، الصيغ غير الصحيحة والفارغة، النص العربي المحيط، Undo / Redo، والحفظ وإعادة الفتح.

---

# 9. المسؤولية الخامسة — Mermaid Interactive Diagrams

## 5.1 — Mermaid Source Model & Security

### الهدف

بناء نموذج مصدر آمن للمخططات، مع المحافظة على بوابة الأمان الحالية:

`NoteMarkdownSafety.isSafeMermaidSource()`

لا تتجاوز هذه البوابة ولا تضعفها.

### المهام

1. فحص Mermaid AST الحالي.
2. تحديد Source Range.
3. استخراج Mermaid Source.
4. تحديد حالة المخطط.
5. التحقق من أنواع المخططات المدعومة في إصدار الاعتمادية الفعلي.
6. التحقق من المصدر قبل العرض.
7. إنشاء Validation Result.
8. تحديد أخطاء التحليل.
9. منع تشغيل المصادر غير المسموحة.
10. التعامل مع المصادر غير المدعومة.
11. الاحتفاظ بالمصدر الأصلي دائمًا.

### الحالات

- Valid.
- Invalid.
- Unsafe.
- Unsupported.
- Empty.

### ملفات مقترحة

```text
interactive/mermaid/
  note_markdown_mermaid_model.dart
  note_markdown_mermaid_validator.dart
  note_markdown_mermaid_security.dart
  note_markdown_mermaid_diagnostic.dart
```

### شروط القبول

- لا يعرض مصدر غير آمن.
- لا يحذف المصدر بسبب فشل العرض.
- لا يتجاوز Security Validator.
- لا ينهار المحرر عند فشل الرسم.

## 5.2 — Mermaid Source Editor & Live Preview

### الهدف

تحرير مصدر Mermaid ومعاينة التعديلات بأمان.

### الوظائف

- عرض المخطط.
- فتح المصدر.
- تعديل المصدر.
- معاينة التعديلات.
- التحقق قبل العرض.
- إظهار أخطاء التحليل.
- إظهار سبب المنع الأمني.
- إعادة المعاينة بعد التعديل.
- حفظ المصدر عبر Transaction.

### أوضاع الواجهة

```text
Preview Mode
      |
      v
Source Editing Mode
      |
      v
Validation
      |
      +----> Invalid
      |
      +----> Unsafe
      |
      +----> Valid
                 |
                 v
              Rendering
```

تحديث المعاينة لا يعدل المستند تلقائيًا. تعديل المستند لا يحدث إلا بعد اعتماد المستخدم.

### شروط القبول

- يمكن تحرير المصدر ومعاينته.
- يبقى المصدر غير الصالح محفوظًا.
- لا يُنفذ المصدر غير الآمن.
- لا يتغير المستند قبل اعتماد التعديل.
- فشل Renderer لا يؤثر في بقية المستند.

## 5.3 — Mermaid Integration, Error Recovery & Regression

### المهام

1. دمج المحرر مع Interactive Infrastructure.
2. دمج Preview مع Renderer.
3. دمج Validation مع Security Gate.
4. ربط التعديل بـ Transactions.
5. دعم Undo / Redo.
6. دعم الحفظ وإعادة الفتح.
7. اختبار المخططات الكبيرة.
8. اختبار المصادر غير الصالحة وغير الآمنة.
9. اختبار الأنواع المدعومة في الاعتمادية الفعلية.
10. اختبار فشل Renderer والتعديل المتكرر.
11. اختبار عدم تلف العناصر المجاورة.

### شروط القبول

يجب إثبات دورة المصدر والتحرير والمعاينة والحفظ والاسترجاع، لا مجرد ظهور المخطط.

---

# 10. المسؤولية السادسة — Interactive Code Blocks

مرجع التدقيق والعقود المعمارية للحزمة 0.1: [Markdown Editor Phase 4 Code Block Audit](docs/architecture/markdown-editor-phase-4-code-block-audit.md). يحدد المرجع حدود AST وSource Mapping وSerializer والتكامل مع Live Editor، ولا ينفذ المسؤوليتين 6.1 أو 6.2.

## 6.1 — Code Block Source Mapping & Editor

### الهدف

تحويل Code Block من عنصر عرض إلى عنصر قابل للتحرير.

مثال:

````markdown
```dart
void main() {
  print('Hello');
}
```
````

### المهام

1. فحص AST الحالي.
2. تحديد Source Range للكتلة ومحتواها.
3. تحديد Fence Prefix وFence Suffix.
4. استخراج لغة الكود.
5. المحافظة على عدد علامات Fence.
6. المحافظة على المسافات البادئة والأسطر الفارغة.
7. دعم تحرير محتوى الكود.
8. فصل تعديل المحتوى عن تعديل اللغة أو حدود Fence.
9. الاحتفاظ بالمصدر الأصلي عند فشل التحليل.

### ملفات مقترحة

```text
interactive/code/
  note_markdown_code_block_model.dart
  note_markdown_code_block_controller.dart
  note_markdown_code_block_source_map.dart
  note_markdown_code_block_serializer.dart
```

### شروط القبول

- Source Range صحيح للمحتوى والحدود.
- لا تختلط عملية تحرير المحتوى بتعديل اللغة أو Fence.
- لا يُفقد المصدر الأصلي.

## 6.2 — Code Editing UI & Integration

### الهدف

إنشاء واجهة تحرير Code Blocks داخل Live Editor.

### الوظائف

- الدخول إلى وضع التحرير.
- تحرير الكود.
- تغيير اللغة إذا كانت مدعومة.
- عرض الكود بعد التعديل.
- اعتماد التعديل أو إلغاؤه.
- نسخ الكود.
- تحديد النص.
- المحافظة على المسافات والأسطر.
- دعم الأكواد الطويلة والنص المختلط.
- عدم تنفيذ الكود تلقائيًا.

### الحالات

- Preview.
- Editing.
- Saving.
- Error.

### شروط القبول

- تعديل الكود لا يفسد Fence.
- لا تُفقد لغة الكود.
- لا يتغير المحتوى خارج Code Block.
- لا ينفذ الكود تلقائيًا.
- Undo / Redo يعملان.
- الحفظ وإعادة الفتح يحافظان على الكود.

---

# 11. حزم التكامل النهائي

## 7.1 — Cross-Element Integration & Regression

### الهدف

اختبار العناصر الستة معًا في مستند واحد.

### المستند الاختباري

يجب أن يحتوي على:

- Heading وParagraph.
- Table.
- External Link وInternal Link.
- Callout.
- Inline Math وBlock Math.
- Mermaid.
- Code Block.
- Toggle.
- Attachment.
- محتوى عربي RTL.
- محتوى عربي/إنجليزي مختلط.

### السيناريو

1. افتح المستند.
2. حرر خلية في الجدول.
3. افتح رابطًا داخليًا.
4. عدّل Callout.
5. عدّل معادلة.
6. عدّل Mermaid.
7. عدّل Code Block.
8. نفّذ Undo وRedo.
9. تنقل بين العناصر.
10. احفظ المستند وأغلقه.
11. أعد فتحه.
12. قارن المحتوى والمصدر.

### اختبارات التعارض والفشل

- تعديل عنصر ثم حذفه.
- تعديل عنصر ثم تعديل عنصر مجاور.
- استخدام Source Range قديم.
- Revision Mismatch.
- وجود Selection أو Composing Range.
- فشل Parser أو Renderer أو الحفظ.
- عدم تلف العناصر المجاورة.

### شروط القبول

- لا فقدان للمحتوى.
- لا تداخل غير صحيح بين Source Ranges.
- AST سليم.
- العناصر المجاورة لا تتأثر.
- Undo / Redo متناسق على مستوى المستند.
- Autosave وPersistence يعملان.
- Toggle وAttachments لا تتراجعان.

## 7.2 — Performance, Accessibility & Release Validation

### الأداء

اختبر مستندات تحتوي على جداول متعددة وكبيرة، ومعادلات طويلة، وMermaid كبير، وCode Blocks طويلة، وعدد كبير من العناصر التفاعلية.

قِس الأداء قبل وبعد. لا تضف تحسينات افتراضية دون قياس.

### إمكانية الوصول

- دعم لوحة المفاتيح.
- التنقل بين الخلايا.
- وضوح حالات التحرير والأخطاء.
- إمكانية تحديد العناصر.
- دعم قارئات الشاشة حيث ينطبق.
- تباين بصري مناسب.

### RTL وIME

اختبر:

- جدولًا عربيًا.
- Callout عربيًا.
- رابطًا داخل فقرة عربية.
- معادلة بين نص عربي.
- Code Block داخل مستند عربي.
- Mermaid داخل مستند RTL.
- التنقل بالمؤشر داخل محتوى مختلط.
- الكتابة العربية والإنجليزية والتبديل بينهما.
- الكتابة داخل الخلايا وCallouts وCode Blocks.
- Composing Range والمحافظة على المؤشر.

يجب تنفيذ اختبارات Android IME الفعلية على جهاز أو محاكي ضمن تحقق المرحلة الرابعة، وليس الاكتفاء باختبارات Widget. المرحلة الثالثة لا تُعد مفتوحة بسبب هذه العبارة؛ فقد أكد المستخدم أنه اختبرها على هاتف فعلي. يجب توثيق نتائج اختبارات المرحلة الرابعة الجديدة بصورة مستقلة.

### شروط القبول النهائية

- نجاح Formatting.
- نجاح Static Analysis.
- نجاح Unit وWidget وIntegration Tests.
- نجاح Regression Tests.
- نجاح Android IME Physical Validation.
- عدم وجود أخطاء حرجة معروفة.
- اكتمال التوثيق.

---

# 12. خريطة الاعتماد بين الحزم

| الحزمة | تعتمد على | شرط البدء |
|---|---|---|
| 0.1 Architecture Audit | لا شيء | أولًا |
| 0.2 Shared Infrastructure | 0.1 | اعتماد العقود |
| 1.1 Table AST | 0.1 | فهم AST والمصدر |
| 1.2 Table UI | 0.2 و1.1 | جاهزية البنية والتحليل |
| 1.3 Table Serialization | 1.1 و1.2 | اكتمال التحرير |
| 2.1 Link Architecture | 0.1 | فهم الروابط والتنقل |
| 2.2 Link Integration | 0.2 و2.1 | جاهزية العقود |
| 3.1 Callout Source | 0.1 و0.2 | جاهزية المصدر والمعاملات |
| 3.2 Callout UI | 3.1 | اكتمال التحليل |
| 4.1 Math Source | 0.1 و0.2 | جاهزية المصدر |
| 4.2 Math UI | 4.1 | اكتمال التشخيص والتحرير |
| 5.1 Mermaid Security | 0.1 | مراجعة بوابة الأمان |
| 5.2 Mermaid Editor | 0.2 و5.1 | جاهزية المصدر والأمان |
| 5.3 Mermaid Integration | 5.2 | اكتمال التحرير والمعاينة |
| 6.1 Code Source | 0.1 و0.2 | جاهزية Source Mapping |
| 6.2 Code UI | 6.1 | اكتمال نموذج المصدر |
| 7.1 Integration | جميع المسؤوليات | اكتمالها |
| 7.2 Release Validation | 7.1 | اجتياز التكامل |

يمكن تنفيذ بعض أعمال التحليل والاختبارات بالتوازي، لكن لا تدمج تغييرات متعارضة في ملفات المحرك أو Document Controller دون تنسيق.

---

# 13. معايير القبول المشتركة

لا تغلق أي حزمة قبل مراجعة هذه المعايير:

| المعيار | المطلوب |
|---|---|
| Architecture | متوافقة مع البنية الحالية |
| Source Integrity | لا تفقد أو تتلف Markdown |
| Transactions | جميع التعديلات عبر المعاملات |
| Revision | التحقق قبل التعديل |
| AST | تحديث صحيح |
| Position Mapping | المحافظة على مواضع النص |
| Selection | عدم فقدان المؤشر دون سبب |
| Undo / Redo | دعم التراجع والإعادة |
| Autosave | حفظ التعديلات |
| Persistence | استرجاع التعديلات بعد إعادة الفتح |
| RTL | دعم المحتوى العربي |
| Unicode | التعامل الصحيح مع Unicode |
| Error Handling | عدم انهيار المحرر عند الفشل |
| Regression | عدم إفساد الوظائف السابقة |
| Tests | اختبارات مناسبة للمسؤولية |
| Documentation | توثيق القرارات والواجهات الجديدة |

---

# 14. سياسة الاختبارات

يجب اختبار كل مسؤولية على ثلاثة مستويات:

## Unit Tests

اختبر Parser وSerializer وSource Mapping وValidator وController وOperations وNavigation Resolver.

## Widget Tests

اختبر فتح وضع التحرير، وتعديل المحتوى، وإلغاء التعديل، واعتماده، وعرض الأخطاء والتنقل بين الحالات.

## Integration Tests

اختبر دورة المستند:

```text
Open Document
      |
      v
Edit Element
      |
      v
Apply Transaction
      |
      v
Update AST
      |
      v
Update Selection
      |
      v
Undo
      |
      v
Redo
      |
      v
Save
      |
      v
Close
      |
      v
Reopen
      |
      v
Verify Markdown
```

لا يكفي اختبار عرض Widget؛ يجب التأكد من سلامة البيانات بعد الحفظ وإعادة الفتح.

---

# 15. بنية الملفات المقترحة

هذه بنية تنظيمية وليست أمرًا بإنشاء كل الملفات دون فحص الموجود. أعد استخدام الموجود، وضع الملفات وفق تنظيم المشروع الفعلي.

```text
lib/features/notes/markdown/
  interactive/
    core/
      note_markdown_interactive_element.dart
      note_markdown_interactive_session.dart
      note_markdown_interactive_edit_result.dart
      note_markdown_interactive_error.dart

    tables/
      note_markdown_table_model.dart
      note_markdown_table_parser.dart
      note_markdown_table_source_map.dart
      note_markdown_table_controller.dart
      note_markdown_table_operations.dart
      note_markdown_table_serializer.dart
      note_markdown_editable_table.dart
      note_markdown_table_cell_editor.dart

    links/
      note_markdown_link_resolver.dart
      note_markdown_navigation_service.dart
      note_markdown_link_handler.dart
      note_markdown_link_target.dart

    callouts/
      note_markdown_callout_model.dart
      note_markdown_callout_controller.dart
      note_markdown_callout_serializer.dart
      note_markdown_editable_callout.dart

    math/
      note_markdown_math_model.dart
      note_markdown_math_editor_controller.dart
      note_markdown_math_diagnostic.dart
      note_markdown_math_validator.dart
      note_markdown_editable_math.dart

    mermaid/
      note_markdown_mermaid_model.dart
      note_markdown_mermaid_validator.dart
      note_markdown_mermaid_security.dart
      note_markdown_mermaid_diagnostic.dart
      note_markdown_editable_mermaid.dart

    code/
      note_markdown_code_block_model.dart
      note_markdown_code_block_controller.dart
      note_markdown_code_block_source_map.dart
      note_markdown_code_block_serializer.dart
      note_markdown_editable_code_block.dart
```

قد يكون من الأفضل وضع بعض الملفات داخل `editor/` أو `services/` وفق تنظيم المشروع. لا تنشئ طبقات مكررة إذا كانت هناك خدمات تؤدي الوظيفة نفسها.

---

# 16. تعليمات تسليم الحزم إلى نموذج ذكاء اصطناعي آخر

يجب أن يحتوي كل تكليف مستقل على:

| القسم | المحتوى |
|---|---|
| Package ID | رقم الحزمة |
| Objective | الهدف |
| Repository Context | الفرع والبنية الحالية |
| Existing Files | الملفات التي يجب فحصها |
| Scope | ما يجب تنفيذه |
| Out of Scope | ما يمنع تنفيذه |
| Architecture Rules | القيود المعمارية |
| Implementation Tasks | المهام التفصيلية |
| Expected Files | الملفات المتوقعة |
| Tests | الاختبارات المطلوبة |
| Acceptance Criteria | شروط القبول |
| Regression Risks | المخاطر |
| Documentation | التوثيق المطلوب |
| Completion Report | تقرير الإنجاز |

## تعليمات التنفيذ الموحدة

يجب تضمين التعليمات التالية في كل تكليف:

1. افحص الفرع الحالي وتأكد من أنك تعمل على الفرع المطلوب.
2. افحص الملفات المرتبطة بالحزمة والاختبارات والقرارات المعمارية.
3. افحص Document Controller وTransactions وAST وRenderer وLive Editor.
4. لا تفترض وجود API قبل التحقق منها.
5. لا تستبدل تنفيذًا قائمًا دون إثبات الحاجة.
6. اجعل Markdown Source مصدر الحقيقة الوحيد.
7. مرر جميع التعديلات عبر Transactions الموجودة.
8. تحقق من Revision وSource Range قبل التعديل.
9. حافظ على AST وPosition Mapping وSelection وIME.
10. دعم Undo وRedo وAutosave وPersistence.
11. دعم العربية وRTL وUnicode.
12. حافظ على الوظائف السابقة.
13. لا تنفذ تحسينات خارج نطاق الحزمة.
14. لا تستخدم حلولًا مؤقتة لإخفاء أخطاء المصدر أو Parser.
15. أضف الاختبارات المناسبة وشغّلها فعليًا.
16. حدّث الوثائق والقرارات المعمارية.
17. لا تدّع نجاح اختبار أو وظيفة لم يتم التحقق منها.

### التعامل مع المشاكل خارج النطاق

إذا تطلب التنفيذ تغييرًا معماريًا خارج نطاق الحزمة:

- حدد المشكلة والملفات المتأثرة.
- اشرح سبب الحاجة إلى التغيير.
- قدم أقل حل آمن ممكن.
- لا تنفذ تغييرًا واسعًا من تلقاء نفسك.
- توقف واطلب القرار إذا كان التغيير يمس سلامة البيانات أو معمارية المستند.

### تقرير الإنجاز الإلزامي

يجب أن يذكر التقرير:

1. ما الذي تم تنفيذه.
2. الملفات المنشأة والمعدلة والمحذوفة.
3. القرارات المعمارية.
4. الاختبارات المضافة.
5. الأوامر التي شُغّلت.
6. النتائج الفعلية للاختبارات.
7. المخاطر والقيود المتبقية.
8. العمل الذي لم يتم التحقق منه.

### شرط الإغلاق

لا تعتبر الحزمة مكتملة حتى تتحقق جميع شروط قبولها، وتنجح الاختبارات ذات الصلة، ولا توجد مشكلة معروفة تؤثر في سلامة Markdown Source أو استقرار المحرر.

---

# 17. استراتيجية GitHub وإدارة التنفيذ

لا تنفذ المرحلة الرابعة في Commit واحد أو PR ضخم.

### تسلسل الفروع المقترح

```text
phase-4-foundation
      |
      v
phase-4-tables
      |
      v
phase-4-links
      |
      v
phase-4-callouts
      |
      v
phase-4-math
      |
      v
phase-4-mermaid
      |
      v
phase-4-code
      |
      v
phase-4-integration
```

### سياسة Git

- احتفظ بالفرع الأساسي دون تغييرات تجريبية غير مبررة.
- أنشئ فرعًا لكل مسؤولية أو حزمة كبيرة.
- لا تنفذ تغييرات متعارضة بالتوازي.
- استخدم Commits صغيرة وواضحة.
- شغّل الاختبارات قبل Push.
- تابع GitHub Actions بعد كل Push.
- افحص Logs عند الفشل وأصلح السبب الجذري.
- لا تدمج أي حزمة قبل نجاح اختبارات قبولها.

### أمثلة Commit Messages

```text
feat(markdown): add interactive editing foundation
feat(markdown): implement table source mapping
feat(markdown): add editable table operations
feat(markdown): implement table serialization
feat(markdown): integrate link navigation
feat(markdown): add editable callouts
feat(markdown): add interactive math editing
feat(markdown): implement safe mermaid editing
feat(markdown): add editable code blocks
test(markdown): add phase 4 integration coverage
```

---

# 18. تعريف اكتمال المرحلة الرابعة

لا تعتبر المرحلة مكتملة حتى تتحقق المعايير التالية:

| المسؤولية | معيار الاكتمال |
|---|---|
| Tables | تحرير الخلايا والصفوف والأعمدة مع حفظ Markdown صحيح |
| Links | حل الروابط والتنقل الآمن والموثوق |
| Callouts | تحرير العنوان والمحتوى مع الحفاظ على الصيغة |
| Math | تحرير LaTeX ومعالجة أخطاء العرض دون فقدان المصدر |
| Mermaid | تحرير المصدر ومعاينة آمنة واستعادة الأخطاء |
| Code Blocks | تحرير الكود دون تلف Fence أو اللغة |
| Transactions | جميع التعديلات عبر النظام المركزي |
| Undo / Redo | يعمل على جميع العناصر |
| Persistence | حفظ وإعادة فتح دون فقدان المحتوى |
| Selection | المحافظة على المؤشر والتحديد |
| RTL | نجاح اختبارات العربية والمحتوى المختلط |
| Regression | عدم تراجع Toggle وAttachments وباقي المحرر |
| CI | نجاح الاختبارات والتحليلات |
| Android IME | نجاح التحقق الفعلي |

نجاح العرض وحده لا يثبت نجاح التحرير. يجب إثبات سلامة المصدر بعد التعديل والتراجع والإعادة والحفظ وإعادة الفتح.

---

# 19. الترتيب التنفيذي الموصى به

| الدفعة | الحزم | الهدف |
|---|---|---|
| الأولى | 0.1 و0.2 | تدقيق البنية وتأسيس العقود |
| الثانية | 1.1 و1.2 و1.3 | الجداول |
| الثالثة | 2.1 و2.2 | الروابط والتنقل |
| الرابعة | 3.1 و3.2 | Callouts |
| الخامسة | 4.1 و4.2 | Math |
| السادسة | 5.1 و5.2 و5.3 | Mermaid |
| السابعة | 6.1 و6.2 | Code Blocks |
| الأخيرة | 7.1 و7.2 | التكامل والتحقق النهائي |

يمكن مراجعة كل دفعة قبل السماح بالانتقال إلى التالية.

---

# 20. القرارات المعمارية النهائية

ثلاثة مبادئ لا ينبغي التنازل عنها:

1. **العناصر ليست مستندات مستقلة:** الجدول والمعادلة والمخطط والكود أجزاء من مستند Markdown واحد.
2. **Document Controller هو بوابة التعديل:** لا تتجاوز الواجهة نظام Transactions.
3. **نجاح العرض ليس نجاح التحرير:** يجب إثبات صحة المصدر بعد التعديل والتراجع والإعادة والحفظ والاسترجاع.

## أول خطوة

ابدأ بالحزمة `0.1 — Architecture Audit & Contracts` وحدها. اعتمد نتائجها قبل بناء Shared Infrastructure أو تنفيذ الجداول. هذا يمنع بناء الحزم التالية على واجهات افتراضية أو افتراضات لم يتم التحقق منها في المشروع.
