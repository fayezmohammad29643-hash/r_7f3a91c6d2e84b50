# P15-Bridge-03 — تقوية عقد Host ونتائج الأوامر

## النطاق

تقوي هذه المرحلة عقد أوامر Host، خصوصاً Undo وRedo، وتفصل بين نتيجة تنفيذ الأمر داخل CodeMirror وبين اكتمال انعكاس أثره في مرآة Dart. لا تغيّر ملكية المستند أو حفظه الدائم، ولا تفعّل CodeMirror كمحرر افتراضي.

## عقد النتيجة

أصبح executeCommand يعيد NoteEditorCommandResult بدلاً من void. يتضمن العقد:

- applied: هل نفّذ المحرر انتقال Undo/Redo فعلياً؟ وتكون false عند عدم وجود خطوة في History.
- synchronization: notRequired للأمر الذي لا يغيّر المستند أو لعدم حدوث تغيير، وcomplete عندما تؤكد Snapshot المترابطة أن مرآة Host وصلت إلى Revision الأمر، وincomplete عندما نجح التنفيذ لكن تعذّر إثبات المزامنة.
- documentId وsessionId: هوية الجلسة التي استقبلت الأمر؛ لا يعاد تفسير النتيجة على أنها تخص جلسة فتحت لاحقاً.
- commandRevision وmirroredRevision: Revision المستهدف وآخر Revision مرآة تم قبولها.

اكتمال المزامنة هنا يعني اكتمال مرآة Dart داخل الذاكرة فقط، ولا يعني انتهاء حفظ Repository/SQLite.

## التنفيذ والحواجز

- يقبل Host من JavaScript لأنواع Undo/Redo قيمة Boolean فعلية فقط. لا يحوّل النصين "true" أو "false" إلى Boolean؛ أي نتيجة ليست Boolean تُرفض كخرق للعقد وتدخل مسار استعادة الصفحة.
- إذا كانت النتيجة false فلا يُطلب Snapshot ولا تُعلن مزامنة مستند لم يتغير.
- إذا كانت النتيجة true، يطلب Host Snapshot مرتبطة بالهوية والجلسة والصفحة الملتقطة قبل الأمر. لا تعلن complete إلا إذا وصلت Snapshot إلى Revision الأمر أو تجاوزتها.
- إذا فقد Host جاهزيته أو انتهت الجلسة بعد أن أعاد المحرر true، تعاد نتيجة applied: true مع synchronization: incomplete. لا تُرسل Snapshot إلى جلسة جديدة ولا تُنسب نتيجة الأمر القديم إليها.
- إعادة فحص Host/page/document generation وEditor ID بعد نقاط الانتظار تمنع تنفيذ أمر مؤجل على صفحة أو جلسة متقاعدة.
- ACK قديم رُفض بعد أن رفع Snapshot المعتمد Outbox watermark لا يطلق Recovery ثانياً؛ لا يُتجاهل إلا إذا أكدت إحصاءات Outbox أن Revision أصبح مغطى وأن Outbox لم يعد محجوباً أو منتظراً Snapshot.

## الاختبارات

تغطي الاختبارات:
1. Undo ثم Redo بنتيجة Boolean صحيحة، مع انتظار Snapshot والتأكد من Revision المرآة.
2. نتيجة No-op لا تطلب Snapshot ولا تدعي حدوث تغيير.
3. نوع إرجاع غير متوقع يؤدي إلى رفض Fail-closed واستعادة صفحة من آخر مرآة مقبولة.
4. وصول Undo بعد فقدان جاهزية Host لا يرسل JavaScript إلى الصفحة.
5. انتهاء الجلسة أثناء تنفيذ Undo يعيد نجاح التطبيق منفصلاً عن عدم اكتمال المزامنة، ويحافظ على الجلسة الجديدة.
6. ACK قديم بعد Snapshot لا يطلق Recovery إضافياً ولا يغير مرآة الاستعادة.
7. اختبار Outbox مباشر يثبت أن ACK قديم لا يحرر رأس FIFO الأحدث بعد Snapshot Fence.
8. اختبار Fake Host يثبت تمييز no-op عن تغيير History المنعكس فوراً.

## حدود الإثبات

هذه الاختبارات تتحقق من عقد Host ومرآة Dart وسلوك Outbox عبر WebView driver اختباري، بالإضافة إلى Outbox JavaScript. ولا تحاكي تأخيرات Android WebView أو لوحة مفاتيح فعلية على جهاز مادي؛ تبقى اختبارات الجهاز جزءاً مستقلاً من القبول النهائي.
