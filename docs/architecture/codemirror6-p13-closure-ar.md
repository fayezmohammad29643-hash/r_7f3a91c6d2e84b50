# P13 — Math: تقرير إغلاق الحزمة

**القرار:** P13 CLOSED — SPIKE IMPLEMENTATION AND AUTOMATED ACCEPTANCE PASS. P14 UNBLOCKED.
**التاريخ:** 31 ديسمبر 2026.
**الفرع:** `research/codemirror6-integration-architecture-20261219`.

## نتائج الوحدات

| الوحدة | النتيجة |
|---|---|
| P13.1 Syntax Contract | PASS — Lezer Inline/Display، الهروب، Unicode، الحدود، الصيغ غير المكتملة وعزل Code Fences. |
| P13.2 Renderer ADR | PASS ضمن Spike — KaTeX 0.19.4 محلي، HTML+MathML، MIT وSIL OFL 1.1، وCSP محلية. |
| P13.3 Widget & Source Mode | PASS — Widget في EditorView نفسه، كشف المصدر بالنقر/Enter/Space ونسخ TeX الخام. |
| P13.4 Cache & Async | PASS — LRU محدود، coalescing، إلغاء الاشتراكات، تجاهل النتائج القديمة وجدولة خارج `toDOM`. |
| P13.5 Failure Fallback | PASS — هوية fail-closed، مصدر خام خامل عند الفشل وتشخيص محدود لا يحتفظ بالمصدر أو تفاصيل الاستثناء. |

## عقد المصدر والتوافق

- `EditorState` هو مالك النص الحي الوحيد؛ Lezer يحدد الحدود ولا يعيد كتابة المصدر أو ينشئ AST موازياً.
- `$...$` للمعادلات Inline غير الفارغة ضمن السطر؛ `$$` على سطر مستقل يحدد Display Math متعدد الأسطر. الصيغ المهروبة/غير المكتملة تبقى نصاً خاماً.
- Math fences المسماة `math` و`latex` و`tex` و`katex` تبقى `FencedCode` خاماً. هذا مقصود ومغطى باختبار `does not parse Math syntax inside fenced code and recognizes legacy Math fence aliases`. التعرف على alias لا يحول محتوى الكتلة إلى Math Widget.
- لا يدعم العقد `\(...\)` أو `\[...\]` أو `\\begin{...}` أو `$$...$$` داخل السطر الواحد.
- أضيف اختبار تكامل يجمع Math داخل جسم Callout وخلية GFM Table ويثبت بقاء المصدر حرفياً.

## Renderer والأمان

- KaTeX 0.19.4 مع `output: htmlAndMathml` و`throwOnError: true` و`trust: false` و`maxExpand: 1000` و`maxSize: 20`.
- المكتبة MIT؛ خطوط KaTeX SIL OFL 1.1، ونص الترخيص موجود في `tool/codemirror6_spike/prototypes/math_renderer/licenses/OFL-1.1.txt`.
- الموارد محلية؛ لا CDN أو اتصال شبكة أو Worker. السماح بـ`data:` محصور في `font-src` لخطوط WOFF2 المضمنة.
- KaTeX مرشح معتمد داخل Spike فقط، وليس Renderer إنتاجياً نهائياً. يبقى `flutter_math_fork` في قارئ Flutter حتى قرار تكافؤ/إنتاج مستقل في P15.

## Cache وAsync وFailure

- Cache خاص بالجلسة: حد 96 إدخالاً ونحو 1 MiB؛ المصدر حتى 16,384 UTF-16 units والناتج حتى 256 KiB لكل صيغة.
- المفتاح يراعي hash المصدر وطوله والمصدر نفسه، نسخة Renderer والثيم ونمط العرض.
- تُجدول صيغة واحدة لكل idle callback مع timer fallback؛ استدعاء KaTeX الفردي متزامن على Main Thread. لم يُضف Worker، وصيغة واحدة مكلفة قد تحجب الإطار.
- لا تُطبق نتيجة إلا مع بقاء المستند وRevision وهوية document/session صالحة. الهوية المفقودة أو استثناء مزودها يمنع طلب Renderer.
- كل فشل يرجع إلى المصدر الخام. التشخيص محدود إلى 40 حدثاً ورموز ثابتة فقط. `OBSERVANT_ENABLE_MATH=false` يعطل Widgets/Cache/Renderer ويحافظ على المصدر.

## الاعتماديات

- **P07:** حراسة Revision/session متوافقة؛ لا إعادة فتح لنطاق دورة حياة Android.
- **P10:** تُستخدم شجرة Lezer ومسار Live Preview القائمان؛ لا Parser أو AST موازٍ.
- **P12 / Callouts:** اختبار تكامل Math مع GFM Table وCallout أضيف ضمن هذا الإغلاق.
- **Flutter / Bridge / SQLite:** لا تغيير في قارئ Flutter أو `flutter_math_fork` أو Bridge أو NotesRepository أو SQLite schema أو `content_md`.

## التحقق النهائي على Code HEAD

**Code HEAD الذي اجتاز جميع البوابات الآلية:** `8d4ab4de5997b54363e521cf7e092916a19af207`.

- [CodeMirror 6 spike validation — #52910482669](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52910482669): **Success**؛ 336 اختبار Node، 0 failures، 0 skipped. بناء الأصول والتحقق من Manifest/Hashes، KaTeX 0.19.4 Prototype/CSP/63 ملف محلي، Math-disabled build، وقياسات الجداول/Math كلها نجحت.
- [Observant Notes consolidated validation — #52910482687](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52910482687): **Success**؛ Flutter analyze و791 اختبار Flutter ناجح، إضافة إلى فحوص التنسيق وP02.3 fixtures.
- [Build Observant APK — #52910482672](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/52910482672): **Success**؛ Flutter analysis/tests، ARM32 Release، TextField Baseline، Renderer QA، Feature-Flag QA، P07 QA، وP12 install-test QA. جميع عمليات رفع Artifacts نجحت. خطوة Telegram `skipped` بشرط الـWorkflow وليست فشلاً.

### Artifacts الناتجة
- Release ARM32: `18308485765`.
- P12 Install Test ARM32: `18308445318`.
- CodeMirror Renderer QA ARM32: `18308255444`.
- P07 QA ARM32: `18308110756`.
- CodeMirror Feature Flag QA ARM32: `18307751510`.
- TextField Baseline Profile: `18307651744`.

أُلغيت نسختا Push المكررتان من CodeMirror وNotes بسبب `concurrency/cancel-in-progress` بعد بدء تشغيل PR validation؛ لا تمثلان فشلاً. Workflows الخاصة بحدث Pull Request على Code HEAD أعلاه اكتملت جميعها بنجاح.

## حدود الإغلاق

لا يدعي هذا الإغلاق قبول TalkBack/MathML أو long-press/Clipboard/IME على Android WebView، ولا p50/p95 لزمن الإطار أو ذاكرة WebView على جهاز فعلي. هذه القياسات تبقى في P15.1/P15.2. نجاح Node أو APK build لا يثبت قبول الجهاز.

لا يجيز إغلاق P13 تفعيل CodeMirror افتراضياً أو حذف TextField/Quill/NoteMarkdownEngine/AST/NoteMarkdownView. الإنتاج والإزالة ضمن P15.

**النتيجة:** P13 مغلقة تنفيذياً وآلياً ضمن Spike؛ P14 — Mermaid أصبحت غير محجوبة ويمكن بدء تنفيذها.
