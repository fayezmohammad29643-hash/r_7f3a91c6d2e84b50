import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/dhikr_model.dart';
import '../widgets/dhikr_share_helper.dart';
import '../../notes/services/note_context_launcher.dart';
import '../../notes/services/note_link_navigation.dart';
import '../../notes/services/note_link_reference_codec.dart';

class DhikrDetailScreen extends StatefulWidget {
  final String categoryTitle;
  final List<DhikrItem> dhikrs;
  final int initialIndex;

  const DhikrDetailScreen({
    super.key,
    required this.categoryTitle,
    required this.dhikrs,
    this.initialIndex = 0,
  });

  @override
  State<DhikrDetailScreen> createState() => _DhikrDetailScreenState();
}

class _DhikrDetailScreenState extends State<DhikrDetailScreen> {
  late PageController _pageController;
  late ScrollController _scrollController;
  int _currentIndex = 0;

  // إدارة العداد لكل ذكر
  late List<int> _remainingCounts;

  // صمام أمان لمنع القفز المزدوج
  bool _isAutoAdvancing = false;

  // حالة توليد الصورة
  bool _isGeneratingImage = false;

  // فتح/إغلاق خيارات المشاركة الثلاثة المباشرة
  bool _isShareExpanded = false;

  // إدارة إظهار الشرح أو المصدر (تبديل حصري: 'none', 'desc', 'ref')
  String _activeExtraSection = 'none';

  @override
  void initState() {
    super.initState();
    final safeInitialIndex = widget.dhikrs.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.dhikrs.length - 1).toInt();
    _currentIndex = safeInitialIndex;
    _pageController = PageController(initialPage: safeInitialIndex);
    _scrollController = ScrollController();
    _remainingCounts = widget.dhikrs.map((d) => d.count).toList();
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// التمرير التلقائي الذكي لكشف المحتوى المفتوح أو العودة للقمة عند الإغلاق
  void _triggerAutoScroll({required bool isExpanding}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        if (isExpanding) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          );
        } else {
          _scrollController.animateTo(
            0.0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          );
        }
      }
    });
  }

  void _onCountTapped() {
    if (_isAutoAdvancing) return;

    HapticFeedback.lightImpact();
    final currentRemain = _remainingCounts[_currentIndex];

    if (currentRemain > 1) {
      setState(() {
        _remainingCounts[_currentIndex] = currentRemain - 1;
      });
    } else if (currentRemain == 1) {
      setState(() {
        _remainingCounts[_currentIndex] = 0;
      });

      if (_currentIndex < widget.dhikrs.length - 1) {
        _isAutoAdvancing = true;
        Future.delayed(const Duration(milliseconds: 280), () {
          if (mounted && _pageController.hasClients) {
            _pageController
                .nextPage(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeInOut,
                )
                .then((_) {
                  if (mounted) _isAutoAdvancing = false;
                });
          } else {
            _isAutoAdvancing = false;
          }
        });
      }
    }
  }

  void _resetCurrentCounter() {
    setState(() {
      _remainingCounts[_currentIndex] = widget.dhikrs[_currentIndex].count;
    });
  }

  double _calculateAdaptiveFontSize(String text) {
    final length = text.length;
    if (length <= 70) return 21.0;
    if (length <= 140) return 18.5;
    if (length <= 250) return 16.0;
    return 14.5;
  }

  double _calculateAdaptiveLineHeight(String text) {
    final length = text.length;
    if (length <= 70) return 1.9;
    if (length <= 140) return 1.8;
    if (length <= 250) return 1.7;
    return 1.65;
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final totalCount = widget.dhikrs.length;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          widget.categoryTitle,
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: settings.appBackgroundTextColor),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (totalCount > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14.0),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: palette.lightContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${NumberFormatterService.format((_currentIndex + 1).toString(), isArabicDigits: isArabicDigits)} / ${NumberFormatterService.format(totalCount.toString(), isArabicDigits: isArabicDigits)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: palette.primary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: widget.dhikrs.length,
                onPageChanged: (index) {
                  setState(() {
                    _currentIndex = index;
                    _activeExtraSection = 'none';
                    _isShareExpanded = false;
                  });
                  if (_scrollController.hasClients) {
                    _scrollController.jumpTo(0.0);
                  }
                },
                itemBuilder: (context, index) {
                  final dhikr = widget.dhikrs[index];
                  return _buildDhikrCard(dhikr, palette, isAr);
                },
              ),
            ),
            _buildSmartCounterBar(palette, isArabicDigits),
          ],
        ),
      ),
    );
  }

  Widget _buildDhikrCard(DhikrItem dhikr, AppPalette palette, bool isAr) {
    final activeDesc = isAr
        ? dhikr.description
        : (dhikr.descriptionEn.isNotEmpty ? dhikr.descriptionEn : dhikr.description);
    final activeRef = isAr
        ? dhikr.reference
        : (dhikr.referenceEn.isNotEmpty ? dhikr.referenceEn : dhikr.reference);

    final hasDesc = activeDesc.isNotEmpty;
    final hasRef = activeRef.isNotEmpty;
    final hasTranslation = !isAr && dhikr.translation.isNotEmpty;

    final double fontSize = _calculateAdaptiveFontSize(dhikr.zekr);
    final double lineHeight = _calculateAdaptiveLineHeight(dhikr.zekr);

    return SingleChildScrollView(
      controller: _scrollController,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 18.0),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderLight),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. نص الذكر العربي
                Text(
                  dhikr.zekr,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontSize: fontSize,
                    height: lineHeight,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                    fontFamily: 'PlaypenSansArabic',
                  ),
                ),

                // 2. الترجمة الإنجليزية (تظهر عند اختيار الإنجليزية)
                if (hasTranslation) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      dhikr.translation,
                      textAlign: TextAlign.left,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.55,
                        fontWeight: FontWeight.w400,
                        color: AppColors.textSecondary,
                        fontFamily: 'PlaypenSansArabic',
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                const SizedBox(height: 10),

                // 3. شريط الأدوات الأساسي
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // زر إظهار/إخفاء خيارات المشاركة
                    _buildSmallActionButton(
                      icon: _isShareExpanded ? Icons.close_rounded : Icons.share_outlined,
                      tooltip: isAr ? 'خيارات المشاركة' : 'Share Options',
                      isActive: _isShareExpanded,
                      palette: palette,
                      onTap: () {
                        final willExpand = !_isShareExpanded;
                        setState(() {
                          _isShareExpanded = willExpand;
                        });
                        _triggerAutoScroll(isExpanding: willExpand);
                      },
                    ),

                    if (hasDesc) ...[
                      const SizedBox(width: 12),
                      _buildSmallActionButton(
                        icon: _activeExtraSection == 'desc' ? Icons.close_rounded : Icons.info_outline_rounded,
                        tooltip: isAr ? 'الشرح والفضل' : 'Explanation',
                        isActive: _activeExtraSection == 'desc',
                        palette: palette,
                        onTap: () {
                          final willOpen = (_activeExtraSection != 'desc');
                          setState(() {
                            _activeExtraSection = willOpen ? 'desc' : 'none';
                          });
                          _triggerAutoScroll(isExpanding: willOpen);
                        },
                      ),
                    ],

                    if (hasRef) ...[
                      const SizedBox(width: 12),
                      _buildSmallActionButton(
                        icon: _activeExtraSection == 'ref' ? Icons.close_rounded : Icons.menu_book_outlined,
                        tooltip: isAr ? 'المصدر والتخريج' : 'Reference',
                        isActive: _activeExtraSection == 'ref',
                        palette: palette,
                        onTap: () {
                          final willOpen = (_activeExtraSection != 'ref');
                          setState(() {
                            _activeExtraSection = willOpen ? 'ref' : 'none';
                          });
                          _triggerAutoScroll(isExpanding: willOpen);
                        },
                      ),
                    ],
                  ],
                ),

                const SizedBox(height: 9),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: () => NoteContextLauncher.createLinkedNote(
                        context,
                        targetType: NoteLinkReferenceCodec.dhikr,
                        targetId: NoteLinkReferenceCodec.dhikrId(
                          category: dhikr.category,
                          zekr: dhikr.zekr,
                        ),
                        metadata: {
                          'category': dhikr.category,
                          'zekr': dhikr.zekr,
                          'reference': dhikr.reference,
                          'label': dhikr.zekr,
                        },
                        suggestedTitle: isAr
                            ? 'ملاحظات حول ${dhikr.category.isEmpty ? 'ذكر' : dhikr.category}'
                            : 'Notes on ${dhikr.category.isEmpty ? 'dhikr' : dhikr.category}',
                        isArabic: isAr,
                      ),
                      icon: Icon(Icons.note_add_outlined, size: 16, color: palette.primary),
                      label: Text(isAr ? 'ملاحظة مرتبطة' : 'Linked note'),
                      style: TextButton.styleFrom(foregroundColor: palette.primary),
                    ),
                    TextButton.icon(
                      onPressed: () => NoteLinkNavigation.showLinkedNotes(
                        context,
                        targetType: NoteLinkReferenceCodec.dhikr,
                        targetId: NoteLinkReferenceCodec.dhikrId(
                          category: dhikr.category,
                          zekr: dhikr.zekr,
                        ),
                        isArabic: isAr,
                      ),
                      icon: const Icon(Icons.sticky_note_2_outlined, size: 16),
                      label: Text(isAr ? 'الملاحظات المرتبطة' : 'Linked notes'),
                      style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                    ),
                  ],
                ),

                // 4. خيارات المشاركة الثلاثة المباشرة
                AnimatedCrossFade(
                  duration: const Duration(milliseconds: 220),
                  crossFadeState: _isShareExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                  firstChild: const SizedBox.shrink(),
                  secondChild: Padding(
                    padding: const EdgeInsets.only(top: 12.0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.borderLight),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _buildShareActionItem(
                            icon: Icons.text_snippet_outlined,
                            label: isAr ? 'نص' : 'Text',
                            palette: palette,
                            onTap: () => DhikrShareHelper.shareAsText(dhikr),
                          ),
                          _buildShareActionItem(
                            icon: Icons.image_outlined,
                            label: isAr ? 'صورة 1080p' : '1080p',
                            isLoading: _isGeneratingImage,
                            palette: palette,
                            onTap: _isGeneratingImage
                                ? null
                                : () async {
                                    setState(() => _isGeneratingImage = true);
                                    await DhikrShareHelper.shareAsImage(dhikr: dhikr, palette: palette);
                                    if (mounted) setState(() => _isGeneratingImage = false);
                                  },
                          ),
                          _buildShareActionItem(
                            icon: Icons.copy_rounded,
                            label: isAr ? 'نسخ' : 'Copy',
                            palette: palette,
                            onTap: () => DhikrShareHelper.copyFormattedText(context, dhikr, isAr),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 5. صندوق الشرح أو التخريج المترجم
                if (_activeExtraSection != 'none') ...[
                  const SizedBox(height: 12),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.lightContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.primary.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _activeExtraSection == 'desc' ? Icons.lightbulb_outline : Icons.bookmark_outline,
                          size: 18,
                          color: palette.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _activeExtraSection == 'desc' ? activeDesc : activeRef,
                            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                              height: 1.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShareActionItem({
    required IconData icon,
    required String label,
    required AppPalette palette,
    required VoidCallback? onTap,
    bool isLoading = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: palette.lightContainer,
                shape: BoxShape.circle,
              ),
              child: isLoading
                  ? SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2, color: palette.primary),
                    )
                  : Icon(icon, size: 17, color: palette.primary),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: palette.dark,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSmallActionButton({
    required IconData icon,
    required String tooltip,
    required AppPalette palette,
    required VoidCallback onTap,
    bool isActive = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isActive ? palette.primary : const Color(0xFFF1F5F9),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 17,
            color: isActive ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }

  // شريط العداد بعد إزالة زر التالي وخيط التقدم ليكون فائق البساطة
  Widget _buildSmartCounterBar(AppPalette palette, bool isArabicDigits) {
    final currentRemain = _remainingCounts[_currentIndex];
    final totalCount = widget.dhikrs[_currentIndex].count;
    final isCompleted = currentRemain == 0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.borderLight, width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // زر إعادة تعيين العداد للذكر الحالي
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.textSecondary, size: 22),
            tooltip: 'إعادة العداد',
            onPressed: _resetCurrentCounter,
          ),

          // كبسولة العداد التفاعلي في المنتصف (نظيفة بدون خيط التقدم)
          GestureDetector(
            onTap: _onCountTapped,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 144,
              height: 52,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isCompleted
                      ? [const Color(0xFF10B981), const Color(0xFF059669)]
                      : palette.cardGradient,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: (isCompleted ? const Color(0xFF10B981) : palette.primary).withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Center(
                child: isCompleted
                    ? const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 24)
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            NumberFormatterService.format(currentRemain.toString(), isArabicDigits: isArabicDigits),
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '/ ${NumberFormatterService.format(totalCount.toString(), isArabicDigits: isArabicDigits)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),

          // موازنة المحاذاة البصرية ليبقى العداد في المنتصف تماماً
          const SizedBox(width: 48),
        ],
      ),
    );
  }
}
