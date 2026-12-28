// FILE: lib/features/quran/widgets/ayah_attachments_dialog.dart
// Description: شاشة ملحقات الآية المدمجة مع دعم عرض كتب التفسير النشطة ديناميكياً
// بنظام الأكورديون المسطح وأسباب النزول (الصحيح المسند + الواحدي) والنسخ الذكي
// ============================================================================

import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/ayah_mapping_result.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/asbab_db_service.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/database/quranpedia_tafsir_service.dart';
import '../../../core/database/quranpedia_e3rab_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../notes/services/note_context_launcher.dart';
import '../../notes/services/note_link_navigation.dart';
import '../../notes/services/note_link_reference_codec.dart';
import '../models/quran_surah_index.dart';
import '../models/quranpedia_tafsir_book.dart';

class AyahAttachmentsDialog extends StatefulWidget {
  final AyahItem ayah;
  final DynamicSurahItem surahMeta;
  final AppPalette palette;
  final bool isAr;
  final String fontFamily;
  final String? riwayahId;

  const AyahAttachmentsDialog({
    super.key,
    required this.ayah,
    required this.surahMeta,
    required this.palette,
    required this.isAr,
    required this.fontFamily,
    this.riwayahId,
  });

  static Future<void> show(
    BuildContext context, {
    required AyahItem ayah,
    required DynamicSurahItem surahMeta,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    String? riwayahId,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (_) => AyahAttachmentsDialog(
        ayah: ayah,
        surahMeta: surahMeta,
        palette: palette,
        isAr: isAr,
        fontFamily: fontFamily,
        riwayahId: riwayahId,
      ),
    );
  }

  @override
  State<AyahAttachmentsDialog> createState() => _AyahAttachmentsDialogState();
}

class _AyahAttachmentsDialogState extends State<AyahAttachmentsDialog> {
  // التبويبات الأربعة المختصرة (0: تفسير، 1: معنى، 2: سبب، 3: إعراب)
  int _selectedTabIndex = 0;

  // إدارة نصوص وحالات كتب التفسير النشطة ديناميكياً
  final Map<int, String?> _tafsirTexts = {};
  final Map<int, String> _tafsirErrors = {};
  final Map<int, bool> _loadingTafsirs = {};
  final Map<int, bool> _tafsirExpansionStates = {};
  final Map<int, bool> _tafsirCopyStates = {};
  final Map<int, Timer?> _tafsirCopyTimers = {};

  // إدارة كتب الإعراب النشطة ونصوصها وحالات النسخ الخاصة بها
  final Map<String, String?> _e3rabTexts = {};
  final Map<String, String> _e3rabErrors = {};
  final Map<String, bool> _loadingE3rab = {};
  final Map<String, bool> _e3rabExpansionStates = {};
  final Map<String, bool> _e3rabCopyStates = {};
  final Map<String, Timer?> _e3rabCopyTimers = {};

  // نصوص وحالات أسباب النزول
  String? _sahihText;
  bool _isLoadingSahih = false;
  bool _sahihLoadAttempted = false;
  String? _sahihLoadError;
  bool _isSahihExpanded = false;

  String? _wahidiText;
  bool _isLoadingWahidi = false;
  bool _wahidiLoadAttempted = false;
  String? _wahidiLoadError;
  bool _isWahidiExpanded = false;

  // حالات أزرار النسخ الذكية العامة
  bool _isAyahCopied = false;
  bool _isContentCopied = false;
  bool _isSahihCopied = false;
  bool _isWahidiCopied = false;

  Timer? _ayahCopyTimer;
  Timer? _contentCopyTimer;
  Timer? _sahihCopyTimer;
  Timer? _wahidiCopyTimer;

  String get _cleanAyahText =>
      widget.ayah.text.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();

  @override
  void initState() {
    super.initState();
    _fetchActiveTafsirs();
    _fetchActiveE3rabBooks();
  }

  @override
  void dispose() {
    _ayahCopyTimer?.cancel();
    _contentCopyTimer?.cancel();
    _sahihCopyTimer?.cancel();
    _wahidiCopyTimer?.cancel();
    for (final timer in _tafsirCopyTimers.values) {
      timer?.cancel();
    }
    for (final timer in _e3rabCopyTimers.values) {
      timer?.cancel();
    }
    super.dispose();
  }

  /// جلب كافة كتب التفسير النشطة ديناميكياً حسب الترتيب المحدد
  Future<void> _fetchActiveTafsirs() async {
    final activeRiwayah = widget.riwayahId ?? QuranDbService.instance.activeRiwayah.id;
    final service = QuranpediaTafsirService.instance;
    await service.init();

    final activeIds = service.activeBookIds;

    for (int i = 0; i < activeIds.length; i++) {
      final bookId = activeIds[i];
      _loadingTafsirs[bookId] = true;
      // افتراضياً: فتح أول تفسير نشط تلقائياً ليرى القارئ التفسير فوراً
      if (i == 0) {
        _tafsirExpansionStates[bookId] = true;
      }

      service.getTafsirForAyah(
        bookId: bookId,
        surahNumber: widget.ayah.surahNumber,
        ayahNumber: widget.ayah.ayahNumber,
        riwayahId: activeRiwayah,
      ).then((text) {
        if (mounted) {
          setState(() {
            _tafsirTexts[bookId] = text;
            _tafsirErrors.remove(bookId);
            _loadingTafsirs[bookId] = false;
          });
        }
      }, onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _tafsirErrors[bookId] = _mappingFailureMessage(error, widget.isAr);
          _loadingTafsirs[bookId] = false;
        });
      });
    }

    if (mounted) setState(() {});
  }

  /// جلب نصوص كتب الإعراب التي فعّلها المستخدم فقط.
  Future<void> _fetchActiveE3rabBooks() async {
    final activeRiwayah = widget.riwayahId ?? QuranDbService.instance.activeRiwayah.id;
    final service = QuranpediaE3rabService.instance;
    await service.init();
    final activeIds = service.activeBookIds;

    for (int i = 0; i < activeIds.length; i++) {
      final bookId = activeIds[i];
      _loadingE3rab[bookId] = true;
      if (i == 0) _e3rabExpansionStates[bookId] = true;

      service.getE3rabForAyah(
        bookId: bookId,
        surahNumber: widget.ayah.surahNumber,
        ayahNumber: widget.ayah.ayahNumber,
        riwayahId: activeRiwayah,
      ).then((text) {
        if (!mounted) return;
        setState(() {
          _e3rabTexts[bookId] = text;
          _e3rabErrors.remove(bookId);
          _loadingE3rab[bookId] = false;
        });
      }, onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _e3rabErrors[bookId] = _mappingFailureMessage(error, widget.isAr);
          _loadingE3rab[bookId] = false;
        });
      });
    }

    if (mounted) setState(() {});
  }

  /// نسخ نص إعراب كتاب محدد مع تأكيد مؤقت.
  void _copySpecificE3rab(String bookTitle, String content, String bookId) {
    HapticFeedback.selectionClick();
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final fullText = '$_cleanAyahText\n[$metaStr]\n\n• $bookTitle:\n$content\n\n— تطبيق ملتزم 🕋';
    Clipboard.setData(ClipboardData(text: fullText));

    _e3rabCopyTimers[bookId]?.cancel();
    setState(() => _e3rabCopyStates[bookId] = true);
    _e3rabCopyTimers[bookId] = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _e3rabCopyStates[bookId] = false);
    });
  }

  /// تنزيل/فتح مصدر الصحيح المسند فقط عند توسيع قسمه لأول مرة.
  Future<void> _loadSahihAsbab() async {
    if (_isLoadingSahih ||
        (_sahihLoadAttempted && _sahihLoadError == null)) {
      return;
    }

    setState(() {
      _sahihLoadAttempted = true;
      _isLoadingSahih = true;
      _sahihLoadError = null;
    });

    final activeRiwayah = widget.riwayahId ?? QuranDbService.instance.activeRiwayah.id;
    try {
      final text = await AsbabDbService.instance.getSahihAsbab(
        surahNumber: widget.ayah.surahNumber,
        ayahNumber: widget.ayah.ayahNumber,
        riwayahId: activeRiwayah,
      );
      if (!mounted) return;
      setState(() {
        _sahihText = text;
        _isLoadingSahih = false;
      });
    } catch (error, stackTrace) {
      debugPrint('AyahAttachmentsDialog: Sahih Asbab load failed: $error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _sahihLoadError = error is AyahMappingException
            ? _mappingFailureMessage(error, widget.isAr)
            : (widget.isAr
                ? 'تعذر تنزيل قاعدة بيانات الصحيح المسند. تحقق من اتصال الإنترنت ثم أعد فتح القسم للمحاولة مجدداً.'
                : 'Could not download the Sahih Asbab database. Check your connection, then reopen this section to retry.');
        _isLoadingSahih = false;
      });
    }
  }

  /// تنزيل/فتح مصدر الواحدي فقط عند توسيع قسمه لأول مرة.
  Future<void> _loadWahidiAsbab() async {
    if (_isLoadingWahidi ||
        (_wahidiLoadAttempted && _wahidiLoadError == null)) {
      return;
    }

    setState(() {
      _wahidiLoadAttempted = true;
      _isLoadingWahidi = true;
      _wahidiLoadError = null;
    });

    final activeRiwayah = widget.riwayahId ?? QuranDbService.instance.activeRiwayah.id;
    try {
      final text = await AsbabDbService.instance.getWahidiAsbab(
        surahNumber: widget.ayah.surahNumber,
        ayahNumber: widget.ayah.ayahNumber,
        riwayahId: activeRiwayah,
      );
      if (!mounted) return;
      setState(() {
        _wahidiText = text;
        _isLoadingWahidi = false;
      });
    } catch (error, stackTrace) {
      debugPrint('AyahAttachmentsDialog: Wahidi Asbab load failed: $error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _wahidiLoadError = error is AyahMappingException
            ? _mappingFailureMessage(error, widget.isAr)
            : (widget.isAr
                ? 'تعذر تنزيل قاعدة بيانات الواحدي. تحقق من اتصال الإنترنت ثم أعد فتح القسم للمحاولة مجدداً.'
                : 'Could not download the Al-Wahidi database. Check your connection, then reopen this section to retry.');
        _isLoadingWahidi = false;
      });
    }
  }


  String _mappingFailureMessage(Object error, bool isAr) {
    if (error is! AyahMappingException) {
      return isAr
          ? 'تعذر تحميل المحتوى العلمي. أعد المحاولة لاحقاً.'
          : 'The scholarly content could not be loaded. Please try again later.';
    }
    switch (error.status) {
      case AyahMappingStatus.noMapping:
        return isAr
            ? 'لا توجد مطابقة موثقة لهذه الآية في خريطة الروايات؛ لم يُستخدم رقم بديل.'
            : 'No verified riwayah mapping exists for this verse; no fallback index was used.';
      case AyahMappingStatus.unsupportedRiwayah:
        return isAr
            ? 'هذه الرواية غير مدعومة في خريطة المطابقة.'
            : 'This riwayah is not supported by the mapping catalog.';
      case AyahMappingStatus.databaseUnavailable:
        return isAr
            ? 'تعذر الوصول إلى قاعدة مطابقة الآيات؛ لم يُحمّل المحتوى المرتبط بها.'
            : 'The ayah mapping database is unavailable; dependent content was not queried.';
      case AyahMappingStatus.invalidMappingData:
        return isAr
            ? 'بيانات المطابقة غير صالحة؛ تم إيقاف تحميل المحتوى حمايةً من ربطه بآية خاطئة.'
            : 'The mapping data is invalid; dependent content was blocked to prevent an incorrect verse link.';
      case AyahMappingStatus.mappingVersionMismatch:
        return isAr
            ? 'إصدار قاعدة المطابقة لا يطابق عقد التطبيق.'
            : 'The mapping database version does not match the application contract.';
      case AyahMappingStatus.invalidCoordinates:
        return isAr
            ? 'إحداثيات السورة أو الآية خارج النطاق الصحيح.'
            : 'The surah or ayah coordinates are outside the valid range.';
      case AyahMappingStatus.exactIdentity:
      case AyahMappingStatus.mapped:
        return isAr
            ? 'تعذر تحميل المحتوى رغم توفر نتيجة مطابقة.'
            : 'Content loading failed despite a resolved mapping.';
    }
  }

  /// مقاس خط تكيفي يتناسب طرداً مع طول نص الآية
  double _calculateAyahFontSize(int characterCount) {
    if (characterCount <= 90) return 17.5;
    if (characterCount <= 220) return 15.5;
    return 14.0;
  }

  /// نسخ نص الآية مع تفعيل أيقونة الصح المؤقتة
  void _copyAyahText() {
    HapticFeedback.selectionClick();
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final fullText = '$_cleanAyahText\n[$metaStr]\n— تطبيق ملتزم 🕋';
    Clipboard.setData(ClipboardData(text: fullText));

    _ayahCopyTimer?.cancel();
    setState(() => _isAyahCopied = true);
    _ayahCopyTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _isAyahCopied = false);
    });
  }

  /// نسخ محتوى كتاب تفسير محدد مع تفعيل أيقونة الصح المؤقتة
  void _copySpecificTafsir(String bookTitle, String content, int bookId) {
    HapticFeedback.selectionClick();
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final fullText = '$_cleanAyahText\n[$metaStr]\n\n• $bookTitle:\n$content\n\n— تطبيق ملتزم 🕋';
    Clipboard.setData(ClipboardData(text: fullText));

    _tafsirCopyTimers[bookId]?.cancel();
    setState(() => _tafsirCopyStates[bookId] = true);
    _tafsirCopyTimers[bookId] = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _tafsirCopyStates[bookId] = false);
    });
  }

  /// نسخ محتوى أسباب النزول لكتاب محدد
  void _copySpecificAsbab(String bookTitle, String content, bool isSahih) {
    HapticFeedback.selectionClick();
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final fullText = '$_cleanAyahText\n[$metaStr]\n\n• $bookTitle:\n$content\n\n— تطبيق ملتزم 🕋';
    Clipboard.setData(ClipboardData(text: fullText));

    if (isSahih) {
      _sahihCopyTimer?.cancel();
      setState(() => _isSahihCopied = true);
      _sahihCopyTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _isSahihCopied = false);
      });
    } else {
      _wahidiCopyTimer?.cancel();
      setState(() => _isWahidiCopied = true);
      _wahidiCopyTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _isWahidiCopied = false);
      });
    }
  }

  /// نسخ محتوى ملحق عام مع تفعيل أيقونة الصح المؤقتة
  void _copyAttachmentContent(String title, String content) {
    HapticFeedback.selectionClick();
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final fullText = '$_cleanAyahText\n[$metaStr]\n\n• $title:\n$content\n\n— تطبيق ملتزم 🕋';
    Clipboard.setData(ClipboardData(text: fullText));

    _contentCopyTimer?.cancel();
    setState(() => _isContentCopied = true);
    _contentCopyTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _isContentCopied = false);
    });
  }

  void _shareFullAyahAndTafsir() {
    HapticFeedback.selectionClick();
    final data = _getContentData(widget.isAr);
    final metaStr = '${widget.surahMeta.nameAr} | ${widget.ayah.ayahNumber}';
    final shareText = '$_cleanAyahText\n[$metaStr]\n\n• ${data.$1}:\n${data.$2}\n\n— تطبيق ملتزم 🕋';
    Share.share(shareText);
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final isAr = widget.isAr;

    final ayahNumStr = NumberFormatterService.format(
      widget.ayah.ayahNumber.toString(),
      isArabicDigits: true,
    );
    final pageNumStr = NumberFormatterService.format(
      widget.ayah.pageNumber.toString(),
      isArabicDigits: true,
    );

    final ayahMetaInlineStr = isAr
        ? '${widget.surahMeta.nameAr}  |  $ayahNumStr  |  ص $pageNumStr'
        : '${widget.surahMeta.nameEn}  |  $ayahNumStr  |  p. $pageNumStr';

    final tabs = [
      isAr ? 'تفسير' : 'Tafsir',
      isAr ? 'معنى' : 'Meaning',
      isAr ? 'سبب' : 'Reason',
      isAr ? 'إعراب' : 'Grammar',
    ];

    final ayahLength = _cleanAyahText.length;
    final ayahFontSize = _calculateAyahFontSize(ayahLength);

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: mediaQuery.size.width * 0.90,
          constraints: BoxConstraints(
            maxHeight: mediaQuery.size.height * 0.82,
          ),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. الشريط العلوي الرشيق
              Padding(
                padding: const EdgeInsets.fromLTRB(14.0, 10.0, 14.0, 6.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 21,
                        color: AppColors.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      splashRadius: 18,
                      onPressed: () => Navigator.pop(context),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.share_outlined,
                        size: 19,
                        color: AppColors.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      splashRadius: 18,
                      tooltip: isAr ? 'مشاركة' : 'Share',
                      onPressed: _shareFullAyahAndTafsir,
                    ),
                  ],
                ),
              ),

              const Divider(height: 1, color: AppColors.borderLight),

              // 2. بطاقة نص الآية المدمجة
              Container(
                margin: const EdgeInsets.fromLTRB(14.0, 8.0, 14.0, 8.0),
                padding: const EdgeInsets.fromLTRB(14.0, 10.0, 14.0, 8.0),
                decoration: BoxDecoration(
                  color: widget.palette.lightContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: widget.palette.primary.withValues(alpha: 0.15),
                    width: 0.8,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: mediaQuery.size.height * 0.23,
                      ),
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        child: Text(
                          _cleanAyahText,
                          textAlign: TextAlign.center,
                          textDirection: TextDirection.rtl,
                          style: TextStyle(
                            fontFamily: widget.fontFamily,
                            fontSize: ayahFontSize,
                            height: 1.65,
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),

                    Row(
                      textDirection: TextDirection.rtl,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          ayahMetaInlineStr,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textMuted,
                            letterSpacing: 0.2,
                          ),
                        ),

                        InkWell(
                          onTap: _copyAyahText,
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.all(3.0),
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              child: _isAyahCopied
                                  ? const Icon(
                                      Icons.check_rounded,
                                      key: ValueKey('ayah_copied'),
                                      size: 15,
                                      color: Color(0xFF10B981),
                                    )
                                  : const Icon(
                                      Icons.copy_rounded,
                                      key: ValueKey('ayah_copy'),
                                      size: 15,
                                      color: AppColors.textMuted,
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.start,
                  children: [
                    TextButton.icon(
                      onPressed: () => NoteContextLauncher.createLinkedNote(
                        context,
                        targetType: NoteLinkReferenceCodec.quranAyah,
                        targetId: NoteLinkReferenceCodec.quranAyahId(
                          surahNumber: widget.ayah.surahNumber,
                          ayahNumber: widget.ayah.ayahNumber,
                        ),
                        metadata: {
                          'surah_number': widget.ayah.surahNumber,
                          'ayah_number': widget.ayah.ayahNumber,
                          'page_number': widget.ayah.pageNumber,
                          'surah_name_ar': widget.surahMeta.nameAr,
                          'surah_name_en': widget.surahMeta.nameEn,
                          'label': widget.isAr
                              ? '${widget.surahMeta.nameAr} · الآية ${widget.ayah.ayahNumber}'
                              : '${widget.surahMeta.nameEn} · Ayah ${widget.ayah.ayahNumber}',
                        },
                        suggestedTitle: widget.isAr
                            ? 'تأملات من سورة ${widget.surahMeta.nameAr} · الآية ${widget.ayah.ayahNumber}'
                            : 'Notes on ${widget.surahMeta.nameEn} · Ayah ${widget.ayah.ayahNumber}',
                        isArabic: widget.isAr,
                      ),
                      icon: Icon(Icons.note_add_outlined, size: 17, color: widget.palette.primary),
                      label: Text(widget.isAr ? 'إنشاء ملاحظة مرتبطة' : 'Create linked note'),
                      style: TextButton.styleFrom(foregroundColor: widget.palette.primary),
                    ),
                    TextButton.icon(
                      onPressed: () => NoteLinkNavigation.showLinkedNotes(
                        context,
                        targetType: NoteLinkReferenceCodec.quranAyah,
                        targetId: NoteLinkReferenceCodec.quranAyahId(
                          surahNumber: widget.ayah.surahNumber,
                          ayahNumber: widget.ayah.ayahNumber,
                        ),
                        isArabic: widget.isAr,
                      ),
                      icon: const Icon(Icons.sticky_note_2_outlined, size: 17),
                      label: Text(widget.isAr ? 'الملاحظات المرتبطة' : 'Linked notes'),
                      style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),

              // 3. شريط التبويبات الرشيقة (تفسير | معنى | سبب | إعراب)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14.0),
                child: Row(
                  children: List.generate(tabs.length, (index) {
                    final isSelected = _selectedTabIndex == index;
                    return Expanded(
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _selectedTabIndex = index;
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 7.0),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: isSelected
                                    ? widget.palette.primary
                                    : Colors.transparent,
                                width: 2.0,
                              ),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            tabs[index],
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: isSelected
                                  ? widget.palette.primary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),

              const Divider(height: 1, color: AppColors.borderLight),

              // 4. المحتوى العلمي للتبويب المختار
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16.0, 10.0, 16.0, 14.0),
                  child: _selectedTabIndex == 0
                      ? _buildTafsirDynamicAccordionSection(isAr)
                      : (_selectedTabIndex == 2
                          ? _buildAsbabAccordionSection(isAr)
                          : (_selectedTabIndex == 3
                              ? _buildE3rabAccordionSection(isAr)
                              : _buildStandardTabContent(isAr))),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// بناء قسم التفسير بنظام الأكورديون المسطح لكافة الكتب النشطة ديناميكياً
  Widget _buildTafsirDynamicAccordionSection(bool isAr) {
    final activeIds = QuranpediaTafsirService.instance.activeBookIds;

    if (activeIds.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24.0),
          child: Text(
            isAr ? 'لا يوجد أي كتاب تفسير نشط حالياً.' : 'No active tafsir selected.',
            style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List.generate(activeIds.length, (index) {
        final bookId = activeIds[index];
        final book = QuranpediaTafsirBook.findById(bookId);
        final bookTitle = book?.name ?? (isAr ? 'كتاب تفسير' : 'Tafsir Book');

        final isLoading = _loadingTafsirs[bookId] ?? true;
        final content = _tafsirErrors[bookId] ?? _tafsirTexts[bookId] ??
            (isAr
                ? 'لا يوجد تفسير متاح لهذه الآية في هذا الكتاب.'
                : 'No tafsir available for this verse in this book.');

        final isExpanded = _tafsirExpansionStates[bookId] ?? false;
        final isCopied = _tafsirCopyStates[bookId] ?? false;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildAccordionItem(
              title: bookTitle,
              content: content,
              isExpanded: isExpanded,
              isLoading: isLoading,
              isCopied: isCopied,
              isAr: isAr,
              onToggle: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _tafsirExpansionStates[bookId] = !isExpanded;
                });
              },
              onCopy: () => _copySpecificTafsir(bookTitle, content, bookId),
            ),
            if (index < activeIds.length - 1)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6.0),
                child: Divider(height: 1, color: AppColors.borderLight),
              ),
          ],
        );
      }),
    );
  }

  /// عرض كل كتب الإعراب النشطة بالتتابع وبالنمط نفسه المستخدم للتفسير.
  Widget _buildE3rabAccordionSection(bool isAr) {
    final service = QuranpediaE3rabService.instance;
    final activeIds = service.activeBookIds;

    if (activeIds.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24.0, horizontal: 8.0),
          child: Text(
            isAr
                ? 'لا يوجد كتاب إعراب نشط حالياً. افتح إعدادات المصحف ثم «إدارة كتب الإعراب» لتنزيل كتاب وإضافته.'
                : 'No grammar book is active. Open Quran Settings > Manage Grammar Books to download and activate one.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.65,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List.generate(activeIds.length, (index) {
        final bookId = activeIds[index];
        final book = QuranpediaE3rabBook.findById(bookId);
        final title = book?.name ?? (isAr ? 'كتاب إعراب' : 'Grammar Book');
        final isLoading = _loadingE3rab[bookId] ?? true;
        final content = _e3rabErrors[bookId] ?? _e3rabTexts[bookId] ??
            (isAr
                ? 'لا يوجد إعراب متاح لهذه الآية في هذا الكتاب.'
                : 'No grammatical analysis is available for this verse in this book.');
        final isExpanded = _e3rabExpansionStates[bookId] ?? false;
        final isCopied = _e3rabCopyStates[bookId] ?? false;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildAccordionItem(
              title: title,
              content: content,
              isExpanded: isExpanded,
              isLoading: isLoading,
              isCopied: isCopied,
              isAr: isAr,
              onToggle: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _e3rabExpansionStates[bookId] = !isExpanded;
                });
              },
              onCopy: () => _copySpecificE3rab(title, content, bookId),
            ),
            if (index < activeIds.length - 1)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6.0),
                child: Divider(height: 1, color: AppColors.borderLight),
              ),
          ],
        );
      }),
    );
  }

  /// بناء قسم أسباب النزول بنظام الأكورديون (الصحيح المسند + الواحدي)
  Widget _buildAsbabAccordionSection(bool isAr) {
    final sahihTitle = isAr ? 'الصحيح المسند من أسباب النزول' : 'Sahih Asbab Al-Nuzul';
    final wahidiTitle = isAr ? 'أسباب النزول (الواحدي)' : 'Asbab Al-Nuzul (Al-Wahidi)';

    final sahihContent = _sahihLoadError ??
        _sahihText ??
        (isAr
            ? 'لم يرد سبب نزول مسند لهذه الآية الكريمة في الصحيح المسند.'
            : 'No recorded authentic occasion of revelation for this verse in Sahih Al-Musnad.');

    final wahidiContent = _wahidiLoadError ??
        _wahidiText ??
        (isAr
            ? 'لم يرد سبب نزول لهذه الآية الكريمة في كتاب الواحدي.'
            : 'No recorded occasion of revelation for this verse in Al-Wahidi.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildAccordionItem(
          title: sahihTitle,
          content: sahihContent,
          isExpanded: _isSahihExpanded,
          isLoading: _isLoadingSahih,
          isCopied: _isSahihCopied,
          isAr: isAr,
          onToggle: () {
            HapticFeedback.selectionClick();
            final shouldExpand = !_isSahihExpanded;
            setState(() {
              _isSahihExpanded = shouldExpand;
            });
            if (shouldExpand) _loadSahihAsbab();
          },
          onCopy: () => _copySpecificAsbab(sahihTitle, sahihContent, true),
        ),

        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6.0),
          child: Divider(height: 1, color: AppColors.borderLight),
        ),

        _buildAccordionItem(
          title: wahidiTitle,
          content: wahidiContent,
          isExpanded: _isWahidiExpanded,
          isLoading: _isLoadingWahidi,
          isCopied: _isWahidiCopied,
          isAr: isAr,
          onToggle: () {
            HapticFeedback.selectionClick();
            final shouldExpand = !_isWahidiExpanded;
            setState(() {
              _isWahidiExpanded = shouldExpand;
            });
            if (shouldExpand) _loadWahidiAsbab();
          },
          onCopy: () => _copySpecificAsbab(wahidiTitle, wahidiContent, false),
        ),
      ],
    );
  }

  /// عنصر أكورديون مسطح ونظيف مع سهم تفاعلي يدور للأعلى عند الفتح وزر نسخ ذكي
  Widget _buildAccordionItem({
    required String title,
    required String content,
    required bool isExpanded,
    required bool isLoading,
    required bool isCopied,
    required bool isAr,
    required VoidCallback onToggle,
    required VoidCallback onCopy,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 2.0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: isExpanded ? widget.palette.primary : widget.palette.dark,
                    ),
                  ),
                ),

                // زر النسخ الذكي التابع لهذا الكتاب
                InkWell(
                  onTap: isLoading ? null : onCopy,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: isCopied
                          ? const Icon(
                              Icons.check_rounded,
                              key: ValueKey('copied'),
                              size: 16,
                              color: Color(0xFF10B981),
                            )
                          : const Icon(
                              Icons.copy_rounded,
                              key: ValueKey('copy'),
                              size: 16,
                              color: AppColors.textSecondary,
                            ),
                    ),
                  ),
                ),

                const SizedBox(width: 4),

                // سهم تفاعلي يدور للأعلى عند الفتح
                AnimatedRotation(
                  turns: isExpanded ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 22,
                    color: isExpanded ? widget.palette.primary : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),

        // المحتوى المنسدل عند التوسيع
        if (isExpanded) ...[
          const SizedBox(height: 6),
          if (isLoading)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14.0),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    color: widget.palette.primary,
                    strokeWidth: 2,
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(4.0, 2.0, 4.0, 8.0),
              child: Text(
                content,
                textAlign: TextAlign.right,
                textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.75,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
        ],
      ],
    );
  }

  /// استرجاع البيانات للتبويبات العامة والـ Share العام
  (String, String) _getContentData(bool isAr) {
    switch (_selectedTabIndex) {
      case 0:
        final activeIds = QuranpediaTafsirService.instance.activeBookIds;
        final buffer = StringBuffer();
        for (final id in activeIds) {
          final book = QuranpediaTafsirBook.findById(id);
          final text = _tafsirTexts[id];
          if (book != null && text != null && text.trim().isNotEmpty) {
            buffer.writeln('• ${book.name}:\n$text\n');
          } else if (book != null && _e3rabErrors[id] != null) {
            buffer.writeln('• ${book.name}:\n${_e3rabErrors[id]}\n');
          } else if (book != null && _tafsirErrors[id] != null) {
            buffer.writeln('• ${book.name}:\n${_tafsirErrors[id]}\n');
          }
        }
        final combined = buffer.toString().trim();
        return (
          isAr ? 'التفسير' : 'Tafsir',
          combined.isNotEmpty
              ? combined
              : (isAr ? 'لا يوجد تفسير متاح لهذه الآية.' : 'No tafsir available.')
        );
      case 1:
        return (
          isAr ? 'معاني الكلمات وغريب القرآن' : 'Vocabulary & Word Meanings',
          isAr
              ? 'بيان المفردات والألفاظ الغريبة الواردة في الآية الكريمة.'
              : 'Detailed breakdown of difficult words and terminology in this verse.'
        );
      case 2:
        final buffer = StringBuffer();
        if (_sahihText != null && _sahihText!.trim().isNotEmpty) {
          buffer.writeln('• الصحيح المسند من أسباب النزول:\n$_sahihText\n');
        } else if (_sahihLoadError != null) {
          buffer.writeln('• الصحيح المسند من أسباب النزول:\n$_sahihLoadError\n');
        }
        if (_wahidiText != null && _wahidiText!.trim().isNotEmpty) {
          buffer.writeln('• أسباب النزول للواحدي:\n$_wahidiText');
        } else if (_wahidiLoadError != null) {
          buffer.writeln('• أسباب النزول للواحدي:\n$_wahidiLoadError');
        }
        final combined = buffer.toString().trim();
        return (
          isAr ? 'أسباب النزول' : 'Reasons for Revelation',
          combined.isNotEmpty
              ? combined
              : (isAr
                  ? 'لم يرد سبب نزول مسند لهذه الآية الكريمة.'
                  : 'No recorded occasion of revelation for this verse.')
        );
      case 3:
        final activeIds = QuranpediaE3rabService.instance.activeBookIds;
        final buffer = StringBuffer();
        for (final id in activeIds) {
          final book = QuranpediaE3rabBook.findById(id);
          final text = _e3rabTexts[id];
          if (book != null && text != null && text.trim().isNotEmpty) {
            buffer.writeln('• ${book.name}:\n$text\n');
          }
        }
        final combined = buffer.toString().trim();
        return (
          isAr ? 'إعراب القرآن الكريم' : 'Quranic Grammar & I\'rab',
          combined.isNotEmpty
              ? combined
              : (isAr
                  ? 'لا يوجد إعراب متاح حالياً. يمكنك تنزيل كتب الإعراب وتفعيلها من إعدادات المصحف.'
                  : 'No grammatical analysis is available. Download and activate a grammar book in Quran Settings.')
        );
      default:
        return (
          isAr ? 'معاني الكلمات وغريب القرآن' : 'Vocabulary & Word Meanings',
          isAr
              ? 'بيان المفردات والألفاظ الغريبة الواردة في الآية الكريمة.'
              : 'Detailed breakdown of difficult words and terminology in this verse.'
        );
    }
  }

  /// بناء المحتوى للتبويبات العادية (معنى، إعراب)
  Widget _buildStandardTabContent(bool isAr) {
    final data = _getContentData(isAr);
    final title = data.$1;
    final body = data.$2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: widget.palette.dark,
                ),
              ),
            ),
            InkWell(
              onTap: () => _copyAttachmentContent(title, body),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(4.0),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: _isContentCopied
                      ? const Icon(
                          Icons.check_rounded,
                          key: ValueKey('content_copied'),
                          size: 16,
                          color: Color(0xFF10B981),
                        )
                      : const Icon(
                          Icons.copy_rounded,
                          key: ValueKey('content_copy'),
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          body,
          textAlign: TextAlign.right,
          textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.75,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}
