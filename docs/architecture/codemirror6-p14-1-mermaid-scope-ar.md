# P14.1 — جرد نطاق Mermaid

**الحالة:** جرد أدلة المستودع مكتمل؛ جرد بيانات الملاحظات الفعلية خارج Git ما زال غير متاح.  
**التاريخ:** 31 ديسمبر 2026.  
**الفرع:** `research/codemirror6-integration-architecture-20261219`.  
**HEAD عند بدء التدقيق:** `fd15e80443e8986bb81ab2cb2b396affc6d94673`.  
**الوحدة:** P14.1 — Scope.

## 1. حدود التدقيق

تم فحص ملفات المصدر والاختبارات وFixtures ومواصفة Markdown وتقارير انتقال المحرر على الفرع المحدد. لا يتضمن اتصال GitHub قاعدة SQLite المحلية للمستخدم ولا بيانات ملاحظات التطبيق غير المصدرة؛ لذلك لا يصح وصف هذا الجرد بأنه مسح شامل لكل الملاحظات الموجودة فعلياً على أجهزة المستخدمين.

## 2. أدلة Mermaid الموجودة في المستودع

| المصدر | الدليل | التصنيف |
|---|---|---|
| `test/fixtures/notes/p09_service_parity.md` | كتلة `mermaid` واحدة بصيغة `flowchart TD` وعقد Source → Export → Import | Fixture تكامل محفوظ |
| `test/performance/notes_editor_baseline_fixtures.dart` | مخطط `flowchart TD` مولد ضمن مستند الأداء الكثيف | Fixture أداء محفوظ |
| `test/features/notes/markdown/note_markdown_engine_test.dart` | اختبار التعرف على كتلة `mermaid` بمخطط `flowchart TD` | تغطية Parser |
| `test/features/notes/markdown/note_markdown_engine_regression_test.dart` | اختبار مصدر Mermaid غير الآمن مع `click` وإبقاء النص في Fallback | تغطية سلامة |
| `test/features/notes/markdown/note_markdown_view_test.dart` | اختبار تفويض Mermaid إلى Renderer محقون | تغطية Reader |
| `docs/notes-markdown-specification.md` §4.8 | مثال Canonical من نوع `flowchart TD`؛ يذكر أيضاً `xychart` و`pie` كأنواع مدعومة بالمواصفة | عقد توثيقي، وليس دليلاً على استعمال فعلي |
| `docs/notes-markdown-specification.md` §4.8 | أسماء Fence قديمة: `chart`, `mmd`, `diagram`, `flowchart`, `mindmap`, `gantt`, `erd`, `erdiagram`, `sequencediagram`, `classdiagram`, `statediagram` | توافق استيراد، وليس إثباتاً لنوع مخطط مستخدم |

**النتيجة المثبتة:** نوع المخطط الوحيد الذي يظهر بمصدر Mermaid فعلي في Fixtures والاختبارات المحفوظة هو **Flowchart — Top Down (`flowchart TD`)**. تكرار هذا المثال في Fixtures لا يثبت أن بقية الأنواع غير مستخدمة في بيانات المستخدم.

## 3. عقد التعرف الحالي في Dart

في `lib/features/notes/markdown/note_markdown_engine.dart` قرب السطر 1281، يصنف المحرك الكتل ذات Fence language التالية كـ`NoteMarkdownNodeType.mermaidBlock`:

- `mermaid` (الاسم القياسي).
- `mmd`, `diagram`, `chart`, `flowchart`, `mindmap`, `gantt`, `erd`, `erdiagram`, `sequencediagram`, `classdiagram`, `statediagram`.

هذا سجل أسماء Fence قديمة كما هو مطبق؛ لا يثبت أن Parser Mermaid يدعم كل صيغة أو أن كل صيغة مستعملة. لا ينبغي تحويل أسماء Fence إلى قائمة أنواع مخططات مدعومة دون Fixture يثبت الصيغة نفسها.

## 4. حدود الأمان الموجودة في Reader

- `lib/features/notes/markdown/note_markdown_safety.dart` يرفض حالياً أنماط `click/callback/href`، ومخططات URI غير الآمنة، و`src/url`، و`!include`، وتوجيهات `%%{`, وعلامات HTML/كياناته.
- `lib/features/notes/markdown/note_markdown_renderer.dart` يمرر المصدر الآمن إلى `MermaidView` من `mermaid_flutter`، ويعرض النص الخام عند المصدر غير الآمن أو خطأ الرسم.
- `pubspec.yaml` يعلن `mermaid_flutter: ^0.5.0` كاعتمادية Reader مستقلة. لا يعني ذلك وجود Mermaid Runtime داخل CodeMirror.
- لا يُعد هذا التدقيق مراجعة أمنية كافية لإعادة استخدام سياسة Reader داخل JavaScript؛ يجب تقييم Mermaid JS وإعداداتها ومخرجات SVG بصورة مستقلة في P14.2/P14.3.

## 5. قرار نطاق P14 المبني على الأدلة

1. يجب أن يكون `mermaid` هو Fence القياسي الذي يستهلكه امتداد CodeMirror.
2. أول Fixture إلزامي لـCodeMirror هو `flowchart TD` المطابق للمصدر الموجود في `p09_service_parity.md`.
3. لا تُسجل `xychart` أو `pie` أو mindmap أو sequence/class/state/ERD/Gantt على أنها مستعملة فعلياً بناءً على أسماء Fence أو ذكر توثيقي فقط.
4. لا تُحذف أسماء Fence القديمة أو تغيّر في Dart Parser ضمن P14؛ هذا ليس هدف P14 ولا يلزم لتكامل CodeMirror.
5. يجب أن يبقى النص الأصلي قابلاً للاسترجاع حرفياً عند تعطيل Renderer أو رفض المصدر أو فشل الرسم.
6. لا تغيير في `NoteMarkdownEngine` أو `NoteMarkdownAst` أو `NoteMarkdownView` أو `mermaid_flutter` أو Bridge أو SQLite أو `content_md` في هذه الوحدة.

## 6. فجوة البيانات والبوابة

بيانات SQLite الفعلية للملاحظات غير متاحة ضمن هذا التدقيق. لإغلاق شرط «الأنواع المستخدمة فعلياً في ملاحظات Observant» بصورة شاملة، يلزم تزويد جرد منقح/مجهول الهوية لمصادر Mermaid الفعلية أو تصدير نصوص Mermaid فقط بعد إزالة محتوى المستخدم الحساس. لا نطلب قاعدة البيانات أو أي بيانات شخصية.

**تصنيف P14.1:**  
- جرد المستودع وFixtures: **PASS**.  
- جرد جميع ملاحظات المستخدم الفعلية: **NOT VERIFIED / PENDING DATA**.  
- لا تُعلن الوحدة مكتملة بالكامل إلى أن تُحسم هذه الفجوة أو يوافق المالك صراحةً على أن نطاق الجرد يقتصر على الأدلة المحفوظة في Git.

## 7. الملفات التي فُحصت

- `docs/architecture/codemirror6-roadmap-v3-ar.md` — P14 وقرارات الملكية.
- `docs/architecture/codemirror6-roadmap-v3-1-execution-details-ar.md` — بوابة P13 إلى P14.
- `docs/notes-markdown-specification.md` — §4.8، سياسة الأمان والـFixtures.
- `test/fixtures/notes/p09_service_parity.md`.
- `test/performance/notes_editor_baseline_fixtures.dart`.
- `lib/features/notes/markdown/note_markdown_engine.dart`.
- `lib/features/notes/markdown/note_markdown_safety.dart`.
- `lib/features/notes/markdown/note_markdown_renderer.dart`.
- `test/features/notes/markdown/note_markdown_engine_test.dart`.
- `test/features/notes/markdown/note_markdown_engine_regression_test.dart`.
- `test/features/notes/markdown/note_markdown_view_test.dart`.
- `tool/codemirror6_spike/README.md` و`package.json` ومصادر P10/P13.
- `pubspec.yaml`.

لم تُجرَ أي تغييرات على كود الإنتاج أو الاختبارات أو الاعتماديات في P14.1.
