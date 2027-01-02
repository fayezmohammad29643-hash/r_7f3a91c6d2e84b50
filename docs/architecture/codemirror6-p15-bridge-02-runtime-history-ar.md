# P15-Bridge-02 — Runtime History على EditorView فعلي

**الحالة:** تنفيذ اختبارات Browser فعلية على CodeMirror `EditorView` مع مسار ChangeBatch/Outbox الإنتاجي. لا تعني نتيجة هذه الاختبارات وحدها اعتماد الجهاز أو IME.

## الهدف

التحقق من أن عمليات الكتابة وUndo/Redo وتراكيب History الصحيحة تتحول إلى ChangeBatches سليمة، وأن كل Revision يُقبل مرة واحدة بالترتيب أو يُغطّى بواسطة Snapshot Recovery صريح.

## تغيير معماري محدود

استُخرج مستمع `EditorView.updateListener` الإنتاجي إلى:

- `src/runtime_change_pipeline.js`

يستخدم Runtime الإنتاجي هذا المستمع مباشرة، كما يستخدمه Browser fixture. لذلك لا تنسخ الاختبارات خوارزمية التسلسل أو قرار زيادة Revision داخل كود اختبار منفصل.

عندما يحتوي `ViewUpdate` على أكثر من `Transaction`، تُسلسَل `ViewUpdate.changes` المجمّعة نسبةً إلى `update.startState.doc` و`update.state.doc` في ChangeBatch واحدة وRevision واحدة. لا يُنشأ Revision لكل transaction فرعية داخل نفس ViewUpdate.

## بيئة الاختبار

- Chromium headless مثبت عبر Playwright.
- Vite يقدم صفحة fixture محلية.
- `EditorView` حقيقي من `@codemirror/view`.
- امتدادات المحرر الأساسية الفعلية، بما فيها `history()` وإعداد `newGroupDelay`.
- ChangeFilter الإنتاجي.
- `createDocumentChangeUpdateListener` الإنتاجي.
- `RevisionChangeOutbox` الإنتاجي مع حدوده وFIFO وACK.
- Host mirror مصغرة للاختبار تطبق ranges باستخدام إزاحات UTF-16، ولا تقبل revision إلا إذا كان `baseRevision` يطابق آخر revision مطبق.

## حالات الاختبار

| الحالة | التحقق |
|---|---|
| كتابة ثم Undo ثم Redo | كل انتقال مستند ينتج revision مستقلاً ويُقبل مرة |
| تغييرات منفصلة ضمن History واحدة | Undo واحد يرجع جميع الكتابات المتجاورة، وRedo يعيدها |
| تغييرات متعددة النطاقات | ChangeSet واحد يحتفظ بكل ranges عند Undo/Redo |
| Redo كبير | إعادة إدراج 8,000 مجموعة عربية/Emoji من دون تجاوز حد الدفعة |
| العربية والتشكيل | سلامة النص وحساب UTF-8 بعد Undo/Redo |
| Emoji وSurrogate pairs | لا رفض بسبب حدود UTF-16، ولا نص غير صالح |
| إدراج وحذف متتابعان | تطبيق كل revision وإعادة تشغيل التاريخ بالترتيب |
| أكثر من Transaction في ViewUpdate | التأكد من وجود Transactionين في تحديث واحد، مع ChangeBatch واحدة وRevision واحدة |
| تغير المستند أثناء Resync | Snapshot fence عند revision معلوم، ثم حجز التغييرات اللاحقة وإعادة بثها بعد قبول Snapshot المطابق |

## شرط القبول

كل حالة تتحقق من:

1. عدم وجود `invalid_batch` أو أي Outbox overflow ناتج عن History صحيحة.
2. عدم رفض ChangeFilter لمعاملة صحيحة.
3. تطابق تسلسل الرسائل مع revisions متتابعة بلا فجوات أو تكرار.
4. لا يُسجل Host ACK إلا بعد تطبيق الـChangeBatch على المرآة والتحقق من revision الأساسي.
5. تتطابق المرآة النهائية مع `EditorView.state.doc`.
6. عند Snapshot Resync، يطابق استئناف Outbox نفس `requestId` وrevision اللذين أُنشئ لهما fence، ثم تُطبق revisions التالية فقط.

## التشغيل

من `tool/codemirror6_spike`:

```sh
npm ci
npx playwright-core install --with-deps --only-shell chromium
npm test
```

ويشغّل workflow الخاص بـCodeMirror نفس تثبيت Chromium و`npm test` تلقائياً.

## حدود النتيجة

هذه الاختبارات تشغّل EditorView فعلياً في Chromium، وتتحقق من عقدة Runtime History وOutbox. لكنها لا تحاكي لوحة مفاتيح Android/Gboard ولا دورة IME الفيزيائية ولا WebView renderer على الجهاز. كما أنها لا تغني عن إعادة سيناريو الجهاز مع تصدير JSONL بعد P15-Bridge-01.
