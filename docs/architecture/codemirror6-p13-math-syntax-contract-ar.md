# عقد صيغ Math في محرر Observant — P13.1

**التاريخ:** 30 ديسمبر 2026  
**النطاق:** تثبيت صيغة المصدر وقواعد Lezer فقط؛ لا يختار هذا المستند Renderer ولا يفعّل Math في مسار الإنتاج.

## مصدر الحقيقة وحدود المسؤولية

- Markdown هو المصدر الحي والوحيد داخل EditorState في CodeMirror 6.
- Lezer يضيف عقد Syntax وحدود مصدر، ولا يعيد كتابة أي حرف ولا ينشئ AST موازياً.
- تبقى NoteMarkdownEngine وAST وNoteMarkdownView وخدمات Dart كما هي لخدمات Observant وقارئ Flutter. ويظل flutter_math_fork مستخدماً في قارئ Flutter حتى يثبت تكافؤ بديل مستقل.
- لا يتغير content_md أو SQLite أو Bridge protocol أو خيار محرر الإنتاج.

## الصيغ المعتمدة

### Inline Math

الصيغة الخارجية هي $...$ داخل السطر نفسه:
- يجب أن يكون التعبير غير فارغ بعد trim().
- لا يجوز أن يعبر التعبير سطراً جديداً.
- لا يعد \$ المهروب فاتحاً أو مغلقاً.
- أول $ غير مهروب يغلق التعبير المفتوح؛ لا يوجد nesting.
- لا يعامل $$ كصيغة Inline.
- إن غاب الإغلاق أو كانت الصيغة فارغة/غير مكتملة، يبقى المصدر نصاً عادياً.

### Display / Block Math

سطر مستقل يحتوي $$ بعد إزالة المسافات البيضاء المحيطة، يليه محتوى متعدد الأسطر، ثم أول سطر لاحق مستقل يحتوي $$:
- يسمح بالأسطر الفارغة.
- حدود العقدة تشمل سطر الفتح والإغلاق والمحتوى.
- لا يوجد nesting.
- عند غياب الإغلاق لا تنشأ عقدة Math ويبقى المصدر الخام.
- لا يفسر محتوى Code Fences كـMath.

### Math fences القديمة

أسماء اللغات المعتمدة هي math وlatex وtex وkatex، دون حساسية لحالة الأحرف. تبقى كتلها ضمن FencedCode وCodeInfo ولا تتحول إلى Parser شيفرة جديد أو محرر متداخل.

## الهروب والتوافق

- عدد فردي من الشرطات العكسية قبل $ يجعله مهروباً؛ عدد زوجي لا يهربه.
- يعامل \$ داخل صيغة Inline كجزء من TeX لا كعلامة إغلاق.
- لا تُعتمد الصيغ الخارجية \(...\) أو \[...\] أو $$...$$ في السطر الواحد أو \begin{...} حتى يضاف دعم صريح ومختبر.
- لا يغير Lezer المصدر أو يزيل delimiters؛ العقد تمثل الحدود فقط.

## نموذج Lezer

يضاف observantMathSyntax إلى تكوين Markdown الحالي بجانب GFM، ويعرّف:
| العقدة | الوظيفة |
|---|---|
| InlineMath | نطاق Inline Math الكامل |
| InlineMathMark | محددا $ |
| DisplayMath | نطاق Block Math الكامل |
| DisplayMathMark | محددا $$ |
| DisplayMathSource | محتوى المعادلة الخام |

لا يضاف Parser Markdown ثانٍ أو شجرة ST مستقلة. وتُستثنى محتويات InlineMath من Decorations الخاصة بـEmphasis/Link/Inline Code كي لا تعيد طبقة Markdown تفسير TeX.

## حدود P13.1

يشمل التسليم عقد الصيغ، امتداد Lezer، اختبارات Syntax والحفاظ على المصدر، وتصحيح مطابقة الهروب في محلل Dart حتى يتعامل مع $ الإغلاق المهروب مثل علامة الفتح.

ولا يشمل اختيار KaTeX أو MathJax أو Runtime أو خطوطاً أو Widget أو Cache أو Async rendering أو Feature Flag أو Fallback خاصاً بالRenderer. تبقى هذه الأعمال في P13.2–P13.5.

لا يعني نجاح P13.1 إغلاق P13 أو تحويل CodeMirror إلى المحرر الافتراضي؛ يظل TextField مسار الرجوع وتبقى صيغة SQLite content_md كما هي.

## الاختبارات المرتبطة

- Node: Inline، الهروب، Unicode، منع عبور الأسطر، الصيغ الفارغة وغير المكتملة، Block متعدد الأسطر، حدود العقد، aliases، وعزل Code Fences.
- Node Live Preview: عدم تطبيق Markdown Decorations داخل InlineMath.
- Dart: delimiters مهروبة، صيغ فارغة ومتعددة الأسطر، وبقاء document.source مطابقاً حرفياً.

## الحالة

**P13.1 — PASS (automated verification) على commit `64ba1e2f7bb06fca8a184f2fec63ffe0831800c4`.**

أدلة التحقق على HEAD واحد:
- CodeMirror 6 spike validation: Workflow `52764599590` — `success`، وجميع خطواته الـ18 نجحت، بما فيها اختبارات Syntax وLive Preview وBridge/Lifecycle.
- Observant Notes consolidated validation: Workflow `52764599583` — `success`، وجميع خطواته الـ16 نجحت، بما فيها تحليل Flutter الكامل ومجموعة Flutter tests واختبار Math المضاف.
- Build Observant APK: Workflow `52764599519` — `success`، وجميع خطواته الـ37 انتهت بنجاح أو تخطٍ اختياري موثق؛ اجتازت اختبارات Flutter وبوابة الجودة وبناء ARM ونسخ QA ورفع Artifacts.

هذا الاعتماد آلي لصيغة المصدر وشجرة Lezer والحفاظ على المصدر فقط. لا يثبت عرض Math على جهاز Android أو أداء Renderer؛ لا يوجد Renderer مختار/منفذ ضمن P13.1 أصلاً، وتبقى هذه البوابات لاحقة لاختيار Renderer في P13.2 ثم Widget/Cache/Fallback. كما لا يحل هذا اعتماد قبول الجهاز الفعلي لتغيير UX في P12.6.
