// ============================================================================
// FILE: lib/features/quran/widgets/quran_range_dialog.dart
// Description: نافذة النطاق بتخطيط أفقي واستبدال فوري للأرقام بدون حذف يدوي
// التحديثات:
// 1. استقبال النطاق النشط مسبقاً (initialFromAyah, initialToAyah, initialVerseRepeat, initialRangeRepeat).
// 2. منع إدخال أي رقم يتجاوز عدد آيات السورة الكلي totalVerses.
// 3. إلغاء التعديل التلقائي العكسي أثناء الكتابة، وتصحيح الترتيب (من <= إلى) عند مغادرة الحقل أو التأكيد.
// ============================================================================

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';

enum RangeDialogAction { recite, tafsir }

class QuranRangeResult {
  final int fromAyah;
  final int toAyah;
  final int verseRepeatCount;
  final int rangeRepeatCount;
  final RangeDialogAction action;

  const QuranRangeResult({
    required this.fromAyah,
    required this.toAyah,
    required this.verseRepeatCount,
    required this.rangeRepeatCount,
    required this.action,
  });
}

class QuranRangeDialog extends StatefulWidget {
  final int? initialAyah;
  final int? initialFromAyah;
  final int? initialToAyah;
  final int initialVerseRepeat;
  final int initialRangeRepeat;
  final int totalVerses;
  final String surahName;
  final AppPalette palette;
  final bool isAr;
  final bool isArabicDigits;

  const QuranRangeDialog({
    super.key,
    this.initialAyah,
    this.initialFromAyah,
    this.initialToAyah,
    this.initialVerseRepeat = 1,
    this.initialRangeRepeat = 1,
    required this.totalVerses,
    required this.surahName,
    required this.palette,
    required this.isAr,
    required this.isArabicDigits,
  });

  static Future<QuranRangeResult?> show(
    BuildContext context, {
    int? initialAyah,
    int? initialFromAyah,
    int? initialToAyah,
    int initialVerseRepeat = 1,
    int initialRangeRepeat = 1,
    required int totalVerses,
    required String surahName,
    required AppPalette palette,
    required bool isAr,
    required bool isArabicDigits,
  }) {
    return showDialog<QuranRangeResult>(
      context: context,
      barrierDismissible: true,
      builder: (_) => QuranRangeDialog(
        initialAyah: initialAyah,
        initialFromAyah: initialFromAyah,
        initialToAyah: initialToAyah,
        initialVerseRepeat: initialVerseRepeat,
        initialRangeRepeat: initialRangeRepeat,
        totalVerses: totalVerses,
        surahName: surahName,
        palette: palette,
        isAr: isAr,
        isArabicDigits: isArabicDigits,
      ),
    );
  }

  @override
  State<QuranRangeDialog> createState() => _QuranRangeDialogState();
}

class _QuranRangeDialogState extends State<QuranRangeDialog> {
  late TextEditingController _fromController;
  late TextEditingController _toController;
  late FocusNode _fromFocusNode;
  late FocusNode _toFocusNode;

  int _fromAyah = 1;
  int _toAyah = 1;
  int _verseRepeat = 1;
  int _rangeRepeat = 1;

  @override
  void initState() {
    super.initState();

    final defaultFrom = widget.initialFromAyah ?? widget.initialAyah ?? 1;
    final defaultTo = widget.initialToAyah ?? widget.initialAyah ?? widget.totalVerses;

    _fromAyah = defaultFrom.clamp(1, widget.totalVerses);
    _toAyah = defaultTo.clamp(1, widget.totalVerses);
    _verseRepeat = widget.initialVerseRepeat.clamp(1, 20);
    _rangeRepeat = widget.initialRangeRepeat.clamp(1, 20);

    _fromController = TextEditingController(text: _fromAyah.toString());
    _toController = TextEditingController(text: _toAyah.toString());

    _fromFocusNode = FocusNode();
    _toFocusNode = FocusNode();

    // استبدال النص بالكامل فور النقر والتحقق من الترتيب عند ترك الحقل
    _fromFocusNode.addListener(() {
      if (_fromFocusNode.hasFocus) {
        _fromController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _fromController.text.length,
        );
      } else {
        _sanitizeFromFieldOnBlur();
      }
    });

    _toFocusNode.addListener(() {
      if (_toFocusNode.hasFocus) {
        _toController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _toController.text.length,
        );
      } else {
        _sanitizeToFieldOnBlur();
      }
    });
  }

  void _sanitizeFromFieldOnBlur() {
    final parsed = int.tryParse(_fromController.text.trim());
    if (parsed == null || parsed < 1) {
      _fromAyah = 1;
    } else {
      _fromAyah = parsed.clamp(1, widget.totalVerses);
    }
    _fromController.text = _fromAyah.toString();
    setState(() {});
  }

  void _sanitizeToFieldOnBlur() {
    final parsed = int.tryParse(_toController.text.trim());
    if (parsed == null || parsed < 1) {
      _toAyah = widget.totalVerses;
    } else {
      _toAyah = parsed.clamp(1, widget.totalVerses);
    }
    _toController.text = _toAyah.toString();
    setState(() {});
  }

  @override
  void dispose() {
    _fromController.dispose();
    _toController.dispose();
    _fromFocusNode.dispose();
    _toFocusNode.dispose();
    super.dispose();
  }

  void _onFromChanged(String val) {
    if (val.trim().isEmpty) return;
    final parsed = int.tryParse(val.trim());
    if (parsed != null) {
      // منع إدخال رقم يتجاوز آيات السورة
      if (parsed > widget.totalVerses) {
        _fromAyah = widget.totalVerses;
        _fromController.text = _fromAyah.toString();
        _fromController.selection = TextSelection.fromPosition(
          TextPosition(offset: _fromController.text.length),
        );
      } else if (parsed >= 1) {
        _fromAyah = parsed;
      }
      setState(() {});
    }
  }

  void _onToChanged(String val) {
    if (val.trim().isEmpty) return;
    final parsed = int.tryParse(val.trim());
    if (parsed != null) {
      // منع إدخال رقم يتجاوز آيات السورة وعدم تعديل حقل (من) أثناء الكتابة
      if (parsed > widget.totalVerses) {
        _toAyah = widget.totalVerses;
        _toController.text = _toAyah.toString();
        _toController.selection = TextSelection.fromPosition(
          TextPosition(offset: _toController.text.length),
        );
      } else if (parsed >= 1) {
        _toAyah = parsed;
      }
      setState(() {});
    }
  }

  void _selectAllSurah() {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    setState(() {
      _fromAyah = 1;
      _toAyah = widget.totalVerses;
      _fromController.text = '1';
      _toController.text = widget.totalVerses.toString();
    });
  }

  void _confirmAndRecite() {
    FocusScope.of(context).unfocus();

    final validFrom = _fromAyah.clamp(1, widget.totalVerses);
    final validTo = _toAyah.clamp(1, widget.totalVerses);

    // ضمان أن البداية دائماً أصغر من أو تساوي النهاية
    final minAyah = math.min(validFrom, validTo);
    final maxAyah = math.max(validFrom, validTo);

    Navigator.pop(
      context,
      QuranRangeResult(
        fromAyah: minAyah,
        toAyah: maxAyah,
        verseRepeatCount: _verseRepeat,
        rangeRepeatCount: _rangeRepeat,
        action: RangeDialogAction.recite,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAll = (_fromAyah == 1 && _toAyah == widget.totalVerses);

    return Center(
      child: Material(
        color: Colors.transparent,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Container(
            width: MediaQuery.of(context).size.width * 0.86,
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.20),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. الترويسة
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.textSecondary),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: widget.isAr ? 'إلغاء' : 'Cancel',
                      onPressed: () => Navigator.pop(context),
                    ),
                    Text(
                      widget.isAr ? 'تحديد النطاق' : 'Select Range',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.check_rounded, size: 23, color: widget.palette.primary),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: widget.isAr ? 'تأكيد' : 'Confirm',
                      onPressed: _confirmAndRecite,
                    ),
                  ],
                ),

                const SizedBox(height: 10),
                const Divider(height: 1, color: AppColors.borderLight),
                const SizedBox(height: 14),

                // 2. بطاقات النطاق الأفقية: "من" و "إلى" وبجانبهما زر "الكل"
                Row(
                  children: [
                    // بطاقة "من" أفقية
                    Expanded(
                      flex: 3,
                      child: _buildHorizontalInputCard(
                        label: widget.isAr ? 'من' : 'From',
                        controller: _fromController,
                        focusNode: _fromFocusNode,
                        onChanged: _onFromChanged,
                      ),
                    ),

                    const SizedBox(width: 8),

                    // بطاقة "إلى" أفقية
                    Expanded(
                      flex: 3,
                      child: _buildHorizontalInputCard(
                        label: widget.isAr ? 'إلى' : 'To',
                        controller: _toController,
                        focusNode: _toFocusNode,
                        onChanged: _onToChanged,
                      ),
                    ),

                    const SizedBox(width: 8),

                    // زر "الكل"
                    Expanded(
                      flex: 2,
                      child: InkWell(
                        onTap: _selectAllSurah,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 48,
                          decoration: BoxDecoration(
                            color: isAll ? widget.palette.primary : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isAll ? widget.palette.primary : AppColors.borderLight,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            widget.isAr ? 'الكل' : 'All',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              color: isAll ? Colors.white : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 14),
                const Divider(height: 1, color: AppColors.borderLight),
                const SizedBox(height: 10),

                // 3. تكرار الآية
                _buildRepeatStepperRow(
                  title: widget.isAr ? 'تكرار الآية' : 'Verse Repeat',
                  count: _verseRepeat,
                  onIncrement: () {
                    if (_verseRepeat < 20) {
                      HapticFeedback.selectionClick();
                      setState(() => _verseRepeat++);
                    }
                  },
                  onDecrement: () {
                    if (_verseRepeat > 1) {
                      HapticFeedback.selectionClick();
                      setState(() => _verseRepeat--);
                    }
                  },
                ),

                const SizedBox(height: 6),

                // 4. تكرار النطاق
                _buildRepeatStepperRow(
                  title: widget.isAr ? 'تكرار النطاق' : 'Range Repeat',
                  count: _rangeRepeat,
                  onIncrement: () {
                    if (_rangeRepeat < 20) {
                      HapticFeedback.selectionClick();
                      setState(() => _rangeRepeat++);
                    }
                  },
                  onDecrement: () {
                    if (_rangeRepeat > 1) {
                      HapticFeedback.selectionClick();
                      setState(() => _rangeRepeat--);
                    }
                  },
                ),

                const SizedBox(height: 14),

                // 5. زري (تلاوة / التفسير)
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _confirmAndRecite,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: widget.palette.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          widget.isAr ? 'تلاوة' : 'Recite',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                widget.isAr
                                    ? 'تفسير النطاق سيتوفر قريباً إن شاء الله'
                                    : 'Range Tafsir coming soon',
                              ),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: const BorderSide(color: AppColors.borderLight),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          widget.isAr ? 'التفسير' : 'Tafsir',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalInputCard({
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required ValueChanged<String> onChanged,
  }) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: focusNode.hasFocus ? widget.palette.primary : AppColors.borderLight,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: widget.palette.primary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              showCursor: false,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
                fontFamily: 'monospace',
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRepeatStepperRow({
    required String title,
    required int count,
    required VoidCallback onIncrement,
    required VoidCallback onDecrement,
  }) {
    final countStr = NumberFormatterService.format(
      count.toString(),
      isArabicDigits: widget.isArabicDigits,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0, horizontal: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                color: count > 1 ? AppColors.textSecondary : AppColors.borderLight,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: count > 1 ? onDecrement : null,
              ),
              Container(
                constraints: const BoxConstraints(minWidth: 36),
                alignment: Alignment.center,
                child: Text(
                  countStr,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: widget.palette.primary,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                color: count < 20 ? widget.palette.primary : AppColors.borderLight,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: count < 20 ? onIncrement : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
