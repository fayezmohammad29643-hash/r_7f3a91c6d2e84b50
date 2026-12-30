// FILE: lib/features/quran/screens/mushaf_page_screen.dart
// Description: قارئ المصحف الشريف مع معالجة شاملة ودقيقة للتنقل العامودي
// والمزامنة المتبادلة بين الوضعين الأفقي والعامودي والبحث وفهرس الصفحات
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../../core/services/quran_audio_service.dart';
import '../../../core/theme/app_text_scaler.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_page_layout_model.dart';
import '../models/quran_surah_index.dart';
import '../widgets/ayah_attachments_dialog.dart';
import 'mushaf_settings_screen.dart';

/// تصنيفات العلامات المرجعية الثلاثة
enum AyahBookmarkType {
  reading,
  recitation,
  attachments,
}

/// مصفوفة الألوان المعتمدة للعلامات المرجعية
class BookmarkColorResolver {
  static (Color reading, Color recitation, Color attachments) getTriad(
    int paletteId,
    AppPalette palette,
  ) {
    switch (paletteId) {
      case 1:
        return (
          palette.primary,
          const Color(0xFF0F766E),
          const Color(0xFF991B1B),
        );
      case 2:
        return (
          palette.primary,
          const Color(0xFF1E40AF),
          const Color(0xFF047857),
        );
      case 3:
        return (
          palette.primary,
          const Color(0xFF1E3A8A),
          const Color(0xFF15803D),
        );
      case 4:
        return (
          palette.primary,
          const Color(0xFF1D4ED8),
          const Color(0xFF991B1B),
        );
      case 5:
        return (
          palette.primary,
          const Color(0xFF0284C7),
          const Color(0xFF475569),
        );
      case 6:
        return (
          palette.primary,
          const Color(0xFF7C5B73),
          const Color(0xFF8A6D4B),
        );
      case 7:
        return (
          palette.primary,
          const Color(0xFF607D5B),
          const Color(0xFF9A7658),
        );
      case 0:
      default:
        return (
          palette.primary,
          const Color(0xFF1E40AF),
          const Color(0xFF991B1B),
        );
    }
  }

  static Color getColor(AyahBookmarkType type, int paletteId, AppPalette palette) {
    final triad = getTriad(paletteId, palette);
    switch (type) {
      case AyahBookmarkType.reading:
        return triad.$1;
      case AyahBookmarkType.recitation:
        return triad.$2;
      case AyahBookmarkType.attachments:
        return triad.$3;
    }
  }
}

/// رسام الشريط المتجهي النحيف للعلامات المرجعية
class _BookmarkRibbonPainter extends CustomPainter {
  final Color color;

  const _BookmarkRibbonPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final w = size.width;
    final h = size.height;
    final notchDepth = h * 0.28;

    final path = Path();
    path.moveTo(1.0, 0.0);
    path.lineTo(w - 1.0, 0.0);
    path.quadraticBezierTo(w, 0.0, w, 1.0);
    path.lineTo(w, h);
    path.lineTo(w / 2, h - notchDepth);
    path.lineTo(0.0, h);
    path.lineTo(0.0, 1.0);
    path.quadraticBezierTo(0.0, 0.0, 1.0, 0.0);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BookmarkRibbonPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// فيزياء تقليب فائقة الخفة والاستجابة للمصحف الأفقي (عتبة 10% ونفضة سريعة)
class SnappyMushafScrollPhysics extends ScrollPhysics {
  final int? anchorIndex;

  const SnappyMushafScrollPhysics({super.parent, this.anchorIndex});

  @override
  SnappyMushafScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SnappyMushafScrollPhysics(
      parent: buildParent(ancestor),
      anchorIndex: anchorIndex,
    );
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }

    final Tolerance tolerance = toleranceFor(position);
    final double page = position.pixels / position.viewportDimension;
    double targetPage;

    // 1. إذا كانت هناك سرعة نفضة أصبع ولو خفيفة (Flick)
    if (velocity < -80.0) {
      targetPage = page.floorToDouble();
    } else if (velocity > 80.0) {
      targetPage = page.ceilToDouble();
    } else {
      // 2. عند السحب البطيء أو الإفلات عند السكون التام: نعتمد عتبة 10% فقط (0.10)
      if (anchorIndex != null) {
        final double delta = page - anchorIndex!;
        if (delta >= 0.10) {
          targetPage = (anchorIndex! + (delta <= 1.0 ? 1 : delta.ceil())).toDouble();
        } else if (delta <= -0.10) {
          targetPage = (anchorIndex! - (delta >= -1.0 ? 1 : (-delta).ceil())).toDouble();
        } else {
          targetPage = anchorIndex!.toDouble();
        }
      } else {
        final double fraction = page - page.floorToDouble();
        targetPage = fraction >= 0.10 ? page.ceilToDouble() : page.floorToDouble();
      }
    }

    final double maxPage = position.maxScrollExtent / position.viewportDimension;
    targetPage = targetPage.clamp(0.0, maxPage);

    final double targetPixels = targetPage * position.viewportDimension;
    if (targetPixels != position.pixels) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        targetPixels,
        velocity,
        tolerance: tolerance,
      );
    }
    return null;
  }
}

class MushafPageScreen extends StatefulWidget {
  final int? initialSurahNumber;
  final int? initialPage;
  final int? initialAyahNumber;
  final DynamicQuranIndex dynamicIndex;

  const MushafPageScreen({
    super.key,
    this.initialSurahNumber,
    this.initialPage,
    this.initialAyahNumber,
    required this.dynamicIndex,
  });

  @override
  State<MushafPageScreen> createState() => _MushafPageScreenState();
}

class _MushafPageScreenState extends State<MushafPageScreen> {
  static const double _kMushafLineWidth = 327.0;
  static const double _kMushafLineHeight = 26.0;
  static const double _kHorizontalQuranFontSize = 14.0;
  static const double _kHorizontalAyahMarkerScale = 1.16;
  static const double _kHorizontalSafeLineWidth = _kMushafLineWidth - 8.0;
  // يبدأ استثناء نهايات السور القصيرة من سورة النبأ إلى سورة الناس.
  static const int _kFirstShortSurahNumber = 78;

  // نعيد استخدام قياسات الكلمات عند إعادة بناء الصفحة أثناء التلاوة.
  final Map<String, double> _horizontalTokenWidthCache = {};

  late final PageController _horizontalPageController;
  late final PageController _verticalSurahsPageController;

  late int _currentSurahNumber;
  late DynamicSurahItem _currentSurahMeta;
  late int _currentPageNumber;
  late int _currentJuzNumber;

  // هدف التمرير الرأسي المؤجل لضمان دقة التنقل في الوضع العامودي
  int? _pendingScrollTargetAyah;
  bool? _lastKnownIsHorizontal;

  final Map<int, List<AyahItem>> _surahsAyatCache = {};
  // الاحتفاظ بمستقبل واحد لكل سورة يمنع تكرار استعلام SQLite عند إعادة بناء الواجهة.
  final Map<int, Future<List<AyahItem>>> _surahAyahFutures = {};
  final Map<int, ScrollController> _surahScrollControllers = {};
  final Map<String, List<QuranPageCanvasItem>> _horizontalCanvasCache = {};
  // نخزن العمليات الجارية فقط؛ بعد اكتمالها تبقى البيانات في الكاش المحدود أعلاه.
  final Map<String, Future<List<QuranPageCanvasItem>>> _horizontalCanvasInFlight = {};
  // تحديث مؤشرات الشريط العلوي دون إعادة بناء شجرة نص السورة كاملة.
  final ValueNotifier<int> _readingPositionRevision = ValueNotifier<int>(0);

  Map<String, Set<AyahBookmarkType>> _activeBookmarks = {};

  // مفاتيح مركبة فريدة ("${surah}_${ayah}") لحل مشكلة اختلاط السور جذرياً
  final Map<String, GlobalKey> _ayahKeys = {};
  final Map<String, TapGestureRecognizer> _textRecognizers = {};
  final Map<String, TapGestureRecognizer> _markerRecognizers = {};

  Timer? _longPressTimer;
  Timer? _singleTapTimer;
  int? _lastTappedSurahNumber;
  int? _lastTappedAyahNumber;
  DateTime _lastTapTime = DateTime.now();
  bool _longPressTriggered = false;

  int? _lastManuallyTappedAyah;
  DateTime? _lastManuallyTappedTime;

  // إدارة حالات شريط التلاوة المدمج
  bool _isSpeedScrubberActive = false;
  bool _isRangeActive = false;
  bool _isCapsuleManuallyShown = false;

  // متحكمات ونطاقات كبسولة النطاق المدمجة
  late TextEditingController _rangeFromController;
  late TextEditingController _rangeToController;
  late FocusNode _rangeFromFocusNode;
  late FocusNode _rangeToFocusNode;
  int _rangeFromAyah = 1;
  int _rangeToAyah = 1;
  int _rangeVerseRepeat = 1;
  int _rangeRangeRepeat = 1;

  int _calculateJuzForPage(int page) {
    if (page <= 1) return 1;
    if (page >= 582) return 30;
    return (((page - 2) ~/ 20) + 1).clamp(1, 30);
  }

  @override
  void initState() {
    super.initState();

    if (widget.initialPage != null) {
      _currentPageNumber = widget.initialPage!;
      final found = widget.dynamicIndex.getSurahForPage(widget.initialPage!);
      _currentSurahMeta = found ?? widget.dynamicIndex.surahs.first;
      _currentSurahNumber = _currentSurahMeta.number;
    } else if (widget.initialSurahNumber != null) {
      _currentSurahMeta = widget.dynamicIndex.surahs.firstWhere(
        (s) => s.number == widget.initialSurahNumber,
        orElse: () => widget.dynamicIndex.surahs.first,
      );
      _currentSurahNumber = _currentSurahMeta.number;
      _currentPageNumber = _currentSurahMeta.startPage;
    } else {
      _currentSurahMeta = widget.dynamicIndex.surahs.first;
      _currentSurahNumber = _currentSurahMeta.number;
      _currentPageNumber = _currentSurahMeta.startPage;
    }

    _currentJuzNumber = _calculateJuzForPage(_currentPageNumber);

    _horizontalPageController = PageController(
      initialPage: (_currentPageNumber - 1).clamp(0, widget.dynamicIndex.totalPages - 1),
    );
    _verticalSurahsPageController = PageController(
      initialPage: _currentSurahNumber - 1,
    );

    _rangeFromAyah = 1;
    _rangeToAyah = _currentSurahMeta.versesCount;
    _rangeFromController = TextEditingController(text: '1');
    _rangeToController = TextEditingController(text: _rangeToAyah.toString());
    _rangeFromFocusNode = FocusNode();
    _rangeToFocusNode = FocusNode();

    _rangeFromFocusNode.addListener(() {
      if (_rangeFromFocusNode.hasFocus) {
        _rangeFromController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _rangeFromController.text.length,
        );
      } else {
        _sanitizeRangeFields();
      }
    });

    _rangeToFocusNode.addListener(() {
      if (_rangeToFocusNode.hasFocus) {
        _rangeToController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _rangeToController.text.length,
        );
      } else {
        _sanitizeRangeFields();
      }
    });

    QuranAudioService.instance.activeAyahNotifier.addListener(_onActiveAyahChanged);
    _loadSavedBookmarks();
    _saveReadingSession();

    _triggerPrefetchForSurroundings(_currentPageNumber);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.read<SettingsProvider>().isHorizontalMushaf) return;
      QuranLayoutService.instance.prioritizePageForHorizontal(
        riwayahId: QuranDbService.instance.activeRiwayah.id,
        pageNumber: _currentPageNumber,
      );
    });

    // تحديد هدف التمرير الرأسي بدقة من اللحظة الأولى
    if (widget.initialAyahNumber != null) {
      _pendingScrollTargetAyah = widget.initialAyahNumber;
    } else if (widget.initialPage != null) {
      _resolveFirstAyahOfPageAndSetTarget(_currentSurahNumber, widget.initialPage!);
    }
  }

  /// جلب آيات السورة بمهمة واحدة مشتركة بين العرض والتمرير الأولي.
  /// يبقى الـ Future ثابتاً للسورة، فلا يعيد FutureBuilder بدء الطلب عند كل rebuild.
  Future<List<AyahItem>> _getSurahAyahsFuture(int surahNumber) {
    return _surahAyahFutures.putIfAbsent(surahNumber, () async {
      final cached = _surahsAyatCache[surahNumber];
      if (cached != null) return cached;

      try {
        final ayahs = await QuranDbService.instance.getAyahsBySurah(surahNumber);
        _surahsAyatCache[surahNumber] = ayahs;
        return ayahs;
      } catch (_) {
        // لا نحتفظ بطلب فاشل حتى يمكن إعادة المحاولة إذا أعيد بناء السورة.
        _surahAyahFutures.remove(surahNumber);
        rethrow;
      }
    });
  }

  /// جلب آيات الصفحة وتجهيز تخطيطها مع منع تكرار العمل للصفحة نفسها.
  Future<List<QuranPageCanvasItem>> _getHorizontalCanvasItems({
    required int pageNumber,
    required String riwayahId,
    required Map<int, String> surahNamesMap,
  }) {
    final cacheKey = '${riwayahId}_$pageNumber';
    final cachedItems = _horizontalCanvasCache[cacheKey];
    if (cachedItems != null && cachedItems.isNotEmpty) {
      return Future<List<QuranPageCanvasItem>>.value(cachedItems);
    }

    final running = _horizontalCanvasInFlight[cacheKey];
    if (running != null) return running;

    late final Future<List<QuranPageCanvasItem>> future;
    future = () async {
      try {
        final pageAyahs = await QuranDbService.instance.getAyahsByPage(pageNumber);
        if (pageAyahs.isEmpty) return <QuranPageCanvasItem>[];

        final items = await QuranLayoutService.instance.getPageCanvasItems(
          pageNumber: pageNumber,
          pageAyahs: pageAyahs,
          riwayahId: riwayahId,
          surahNamesMap: surahNamesMap,
        );

        // لا نعيد إدخال صفحة قديمة في الكاش إذا اكتمل تحميلها بعد تقليب عدة صفحات.
        if (items.isNotEmpty && mounted &&
            (_currentPageNumber - pageNumber).abs() <= 5) {
          _horizontalCanvasCache[cacheKey] = items;
        }
        return items;
      } catch (error, stackTrace) {
        debugPrint('Mushaf page preparation failed ($cacheKey): $error\n$stackTrace');
        return <QuranPageCanvasItem>[];
      } finally {
        if (identical(_horizontalCanvasInFlight[cacheKey], future)) {
          _horizontalCanvasInFlight.remove(cacheKey);
        }
      }
    }();

    _horizontalCanvasInFlight[cacheKey] = future;
    return future;
  }

  /// إيجاد أول آية تقع في الصفحة المستهدفة داخل السورة وجدولتها كهدف للتمرير الرأسي.
  Future<void> _resolveFirstAyahOfPageAndSetTarget(int surahNumber, int targetPage) async {
    try {
      final ayats = await _getSurahAyahsFuture(surahNumber);
      final match = ayats.where((a) => a.pageNumber == targetPage).firstOrNull;
      final targetAyah = match ??
          ayats.where((a) => a.pageNumber >= targetPage).firstOrNull ??
          ayats.firstOrNull;

      if (targetAyah != null && mounted) {
        _pendingScrollTargetAyah = targetAyah.ayahNumber;
        _scrollToTargetAyahInVerticalMode(targetAyah.ayahNumber);
      }
    } catch (_) {}
  }

  /// تنفيذ التمرير الرأسي الدقيق نحو الآية المستهدفة فور وجودها في شجرة الودجت
  void _scrollToTargetAyahInVerticalMode(int targetAyah) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final keyStr = '${_currentSurahNumber}_$targetAyah';
      final targetContext = _ayahKeys[keyStr]?.currentContext;
      final scrollController = _surahScrollControllers[_currentSurahNumber];

      if (targetContext != null && scrollController != null && scrollController.hasClients) {
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.12,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
        _pendingScrollTargetAyah = null;
      } else {
        // إعادة المحاولة عند اكتمال أول إطار للرسم إن لم تنتهِ الودجت بعد
        WidgetsBinding.instance.endOfFrame.then((_) {
          if (!mounted || _pendingScrollTargetAyah == null) return;
          final retryContext = _ayahKeys[keyStr]?.currentContext;
          if (retryContext != null && retryContext.mounted &&
              scrollController != null && scrollController.hasClients) {
            Scrollable.ensureVisible(
              retryContext,
              alignment: 0.12,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
            );
            _pendingScrollTargetAyah = null;
          }
        });
      }
    });
  }

  void _sanitizeRangeFields() {
    final parsedFrom = int.tryParse(_rangeFromController.text.trim()) ?? 1;
    final parsedTo = int.tryParse(_rangeToController.text.trim()) ?? _currentSurahMeta.versesCount;

    _rangeFromAyah = parsedFrom.clamp(1, _currentSurahMeta.versesCount);
    _rangeToAyah = parsedTo.clamp(1, _currentSurahMeta.versesCount);

    _rangeFromController.text = _rangeFromAyah.toString();
    _rangeToController.text = _rangeToAyah.toString();
    if (mounted) setState(() {});
  }

  void _triggerPrefetchForSurroundings(int page) {
    final riwayahId = QuranDbService.instance.activeRiwayah.id;

    // نكتفي بنافذة قريبة لتجنب منافسة تجهيز الصفحات الظاهرة على واجهة المستخدم.
    QuranLayoutService.instance.prefetchAdjacentPages(
      currentPage: page,
      riwayahId: riwayahId,
      window: 2,
    );

    final Map<int, String> surahNamesMap = {
      for (final s in widget.dynamicIndex.surahs) s.number: s.nameAr
    };

    // تجهيز أقرب صفحتين فقط (سابقة ولاحقة) ومشاركة نفس Future مع PageView.
    for (final offset in [-1, 1]) {
      final pNum = page + offset;
      if (pNum >= 1 && pNum <= widget.dynamicIndex.totalPages) {
        unawaited(
          _getHorizontalCanvasItems(
            pageNumber: pNum,
            riwayahId: riwayahId,
            surahNamesMap: surahNamesMap,
          ),
        );
      }
    }

    // حافظ على نطاق صغير للكاش. استخدم آخر فاصل لأن معرف الرواية قد يحتوي على _.
    _horizontalCanvasCache.removeWhere((key, _) {
      final separator = key.lastIndexOf('_');
      if (separator < 0) return false;
      final cachedPage = int.tryParse(key.substring(separator + 1));
      return cachedPage != null &&
          (cachedPage < page - 5 || cachedPage > page + 5);
    });
  }

  Future<void> _saveReadingSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_active_screen', 'mushaf');
      await prefs.setInt('last_mushaf_surah', _currentSurahNumber);
      await prefs.setInt('last_mushaf_page', _currentPageNumber);
    } catch (_) {}
  }

  Future<void> _clearReadingSessionOnExit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_active_screen');
    } catch (_) {}
  }

  Future<void> _loadSavedBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('saved_mushaf_multi_bookmarks');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = json.decode(jsonStr) as Map<String, dynamic>;
        final Map<String, Set<AyahBookmarkType>> loaded = {};
        decoded.forEach((key, val) {
          if (val is List) {
            loaded[key] = val
                .map((e) => AyahBookmarkType.values.where((t) => t.name == e).firstOrNull)
                .whereType<AyahBookmarkType>()
                .toSet();
          }
        });
        if (mounted) {
          setState(() {
            _activeBookmarks = loaded;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _persistBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, List<String>> serialized = {};
      _activeBookmarks.forEach((key, val) {
        if (val.isNotEmpty) {
          serialized[key] = val.map((e) => e.name).toList();
        }
      });
      await prefs.setString('saved_mushaf_multi_bookmarks', json.encode(serialized));
    } catch (_) {}
  }

  void _onActiveAyahChanged() {
    final activeAyah = QuranAudioService.instance.activeAyahNotifier.value;
    final activeSurah = QuranAudioService.instance.activeSurahNotifier.value;

    if (activeSurah != null && activeAyah != null && mounted) {
      final settings = context.read<SettingsProvider>();

      if (settings.isHorizontalMushaf) {
        QuranDbService.instance.getAyahsBySurah(activeSurah).then((ayat) {
          final targetAyahItem = ayat.where((a) => a.ayahNumber == activeAyah).firstOrNull;
          if (targetAyahItem != null && targetAyahItem.pageNumber != _currentPageNumber) {
            final targetPage = targetAyahItem.pageNumber;
            if (_horizontalPageController.hasClients) {
              _horizontalPageController.animateToPage(
                targetPage - 1,
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
              );
            }
          }
        });
      } else if (activeSurah == _currentSurahNumber) {
        final isRecentlyManual = _lastManuallyTappedAyah == activeAyah &&
            _lastManuallyTappedTime != null &&
            DateTime.now().difference(_lastManuallyTappedTime!).inMilliseconds < 2500;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          final keyStr = '${activeSurah}_$activeAyah';
          final keyContext = _ayahKeys[keyStr]?.currentContext;
          final scrollController = _surahScrollControllers[_currentSurahNumber];

          if (keyContext != null && scrollController != null && scrollController.hasClients) {
            final box = keyContext.findRenderObject() as RenderBox?;
            if (box != null && box.hasSize) {
              final position = box.localToGlobal(Offset.zero);
              final mediaQuery = MediaQuery.of(context);
              final topBarHeight = 38.0 + mediaQuery.padding.top;
              final screenHeight = mediaQuery.size.height;

              final visibleTop = topBarHeight + 10;
              final visibleBottom = screenHeight - mediaQuery.padding.bottom - 75;

              final itemTop = position.dy;
              final itemBottom = position.dy + box.size.height;

              final isOutside = (itemTop < visibleTop) || (itemBottom > visibleBottom);

              if (isOutside && !isRecentlyManual) {
                Scrollable.ensureVisible(
                  keyContext,
                  alignment: 0.20,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                );
              }
            }
          }
        });
      }
    }
  }

  void _disposeRecognizers() {
    for (final r in _textRecognizers.values) {
      r.dispose();
    }
    _textRecognizers.clear();
    for (final r in _markerRecognizers.values) {
      r.dispose();
    }
    _markerRecognizers.clear();
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _singleTapTimer?.cancel();
    QuranAudioService.instance.activeAyahNotifier.removeListener(_onActiveAyahChanged);
    _disposeRecognizers();
    _horizontalPageController.dispose();
    _verticalSurahsPageController.dispose();
    _rangeFromController.dispose();
    _rangeToController.dispose();
    _rangeFromFocusNode.dispose();
    _rangeToFocusNode.dispose();
    _readingPositionRevision.dispose();
    for (final c in _surahScrollControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _handleMarginTap() {
    final bool isCurrentlyVisible = QuranAudioService.instance.isPlaying ||
        QuranAudioService.instance.currentAyah != null ||
        _isRangeActive ||
        _isCapsuleManuallyShown;

    if (isCurrentlyVisible) {
      QuranAudioService.instance.stop();
      setState(() {
        _isCapsuleManuallyShown = false;
        _isRangeActive = false;
        _isSpeedScrubberActive = false;
      });
    } else {
      setState(() {
        _isCapsuleManuallyShown = true;
      });
    }
  }

  Future<void> _reciteAyahNumber(int surahNumber, int ayahNumber) async {
    _lastManuallyTappedAyah = ayahNumber;
    _lastManuallyTappedTime = DateTime.now();

    QuranAudioService.instance.activeSurahNotifier.value = surahNumber;
    QuranAudioService.instance.activeAyahNotifier.value = ayahNumber;

    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playAyah(
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      riwayahId: riwayahId,
    );
  }

  Future<AyahItem> _getAyahItem(int surahNumber, int ayahNumber) async {
    final list = await QuranDbService.instance.getAyahsBySurah(surahNumber);
    return list.where((a) => a.ayahNumber == ayahNumber).firstOrNull ??
        AyahItem(
          surahNumber: surahNumber,
          ayahNumber: ayahNumber,
          pageNumber: 1,
          text: '',
        );
  }

  void _shareAyahItem(AyahItem ayah) {
    final cleanText = ayah.text.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();
    final surahName = widget.dynamicIndex.surahs
            .where((s) => s.number == ayah.surahNumber)
            .firstOrNull
            ?.nameAr ??
        _currentSurahMeta.nameAr;
    final shareText = '$cleanText\n[سورة $surahName - الآية ${ayah.ayahNumber}]\nتطبيق ملتزم 🕋';
    Share.share(shareText);
  }

  void _openAyahAttachmentsSheet(AyahItem ayah, AppPalette palette, bool isAr, String fontFamily) {
    final surahMeta = widget.dynamicIndex.surahs
            .where((s) => s.number == ayah.surahNumber)
            .firstOrNull ??
        _currentSurahMeta;
    AyahAttachmentsDialog.show(
      context,
      ayah: ayah,
      surahMeta: surahMeta,
      palette: palette,
      isAr: isAr,
      fontFamily: fontFamily,
      riwayahId: QuranDbService.instance.activeRiwayah.id,
    );
  }

  int? _findExistingMarkedAyah(int surahNumber, AyahBookmarkType type) {
    final prefix = '${surahNumber}_';
    for (final entry in _activeBookmarks.entries) {
      if (entry.key.startsWith(prefix) && entry.value.contains(type)) {
        final parts = entry.key.split('_');
        if (parts.length == 2) {
          return int.tryParse(parts[1]);
        }
      }
    }
    return null;
  }

  void _showBookmarkOptionsSheet({
    required int surahNumber,
    required int ayahNumber,
    required bool isAr,
    required int paletteId,
    required AppPalette palette,
  }) {
    HapticFeedback.lightImpact();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final triad = BookmarkColorResolver.getTriad(paletteId, palette);

            final markedReadingAyah = _findExistingMarkedAyah(surahNumber, AyahBookmarkType.reading);
            final markedRecitationAyah = _findExistingMarkedAyah(surahNumber, AyahBookmarkType.recitation);
            final markedAttachmentsAyah = _findExistingMarkedAyah(surahNumber, AyahBookmarkType.attachments);

            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20.0, 12.0, 20.0, 24.0),
                child: Column(
                  mainAxisSize: minAxisSize(),
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: AppColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Text(
                      '${isAr ? "علامات سورة" : "Surah"} ${_currentSurahMeta.nameAr} • ${isAr ? "الآية" : "Ayah"} $ayahNumber',
                      style: const TextStyle(
                        fontSize: 15.0,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildSmartBookmarkOptionButton(
                          type: AyahBookmarkType.reading,
                          title: isAr ? 'علامة مرجعية' : 'Bookmark',
                          defaultIcon: Icons.bookmark_rounded,
                          color: triad.$1,
                          currentAyah: ayahNumber,
                          assignedAyah: markedReadingAyah,
                          onAction: () => _handleSmartBookmarkAction(
                            surahNumber: surahNumber,
                            ayahNumber: ayahNumber,
                            type: AyahBookmarkType.reading,
                            setSheetState: setSheetState,
                          ),
                        ),
                        _buildSmartBookmarkOptionButton(
                          type: AyahBookmarkType.recitation,
                          title: isAr ? 'تلاوة' : 'Recitation',
                          defaultIcon: Icons.volume_up_rounded,
                          color: triad.$2,
                          currentAyah: ayahNumber,
                          assignedAyah: markedRecitationAyah,
                          onAction: () => _handleSmartBookmarkAction(
                            surahNumber: surahNumber,
                            ayahNumber: ayahNumber,
                            type: AyahBookmarkType.recitation,
                            setSheetState: setSheetState,
                          ),
                        ),
                        _buildSmartBookmarkOptionButton(
                          type: AyahBookmarkType.attachments,
                          title: isAr ? 'ملحقات' : 'Attachments',
                          defaultIcon: Icons.menu_book_rounded,
                          color: triad.$3,
                          currentAyah: ayahNumber,
                          assignedAyah: markedAttachmentsAyah,
                          onAction: () => _handleSmartBookmarkAction(
                            surahNumber: surahNumber,
                            ayahNumber: ayahNumber,
                            type: AyahBookmarkType.attachments,
                            setSheetState: setSheetState,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  MainAxisSize minAxisSize() => MainAxisSize.min;

  Widget _buildSmartBookmarkOptionButton({
    required AyahBookmarkType type,
    required String title,
    required IconData defaultIcon,
    required Color color,
    required int currentAyah,
    required int? assignedAyah,
    required VoidCallback onAction,
  }) {
    final bool isUnassigned = (assignedAyah == null);
    final bool isAssignedToThis = (assignedAyah == currentAyah);
    final bool isAssignedToOther = (!isUnassigned && !isAssignedToThis);

    return GestureDetector(
      onTap: onAction,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: isAssignedToThis
                      ? color
                      : (isAssignedToOther ? color.withValues(alpha: 0.12) : const Color(0xFFF8FAFC)),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: (isAssignedToThis || isAssignedToOther) ? color : AppColors.borderLight,
                    width: isAssignedToThis ? 2.0 : 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: isUnassigned
                    ? Icon(defaultIcon, size: 24, color: color)
                    : Text(
                        NumberFormatterService.format(
                          assignedAyah.toString(),
                          isArabicDigits: true,
                        ),
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                          color: isAssignedToThis ? Colors.white : color,
                          fontFamily: 'PlaypenSansArabic',
                        ),
                      ),
              ),
              if (isAssignedToThis)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                )
              else if (isAssignedToOther)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      size: 12,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: TextStyle(
              fontSize: 12.0,
              fontWeight: (isAssignedToThis || isAssignedToOther) ? FontWeight.bold : FontWeight.w500,
              color: (isAssignedToThis || isAssignedToOther) ? color : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  void _handleSmartBookmarkAction({
    required int surahNumber,
    required int ayahNumber,
    required AyahBookmarkType type,
    required void Function(void Function()) setSheetState,
  }) {
    HapticFeedback.lightImpact();
    final targetKey = '${surahNumber}_$ayahNumber';
    final surahPrefix = '${surahNumber}_';

    setState(() {
      final currentSet = _activeBookmarks[targetKey] ?? {};
      final isAssignedToThis = currentSet.contains(type);

      if (isAssignedToThis) {
        currentSet.remove(type);
        if (currentSet.isEmpty) {
          _activeBookmarks.remove(targetKey);
        } else {
          _activeBookmarks[targetKey] = currentSet;
        }
      } else {
        for (final entry in _activeBookmarks.entries) {
          if (entry.key.startsWith(surahPrefix) && entry.value.contains(type)) {
            entry.value.remove(type);
          }
        }
        _activeBookmarks.removeWhere((k, v) => v.isEmpty);

        final newSet = _activeBookmarks[targetKey] ?? {};
        newSet.add(type);
        _activeBookmarks[targetKey] = newSet;
      }
    });

    setSheetState(() {});
    _persistBookmarks();
  }

  void _onAyahTouchDown(int surahNumber, int ayahNumber) {
    _longPressTriggered = false;
    _longPressTimer?.cancel();

    _longPressTimer = Timer(const Duration(milliseconds: 380), () async {
      _longPressTriggered = true;
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _lastTappedSurahNumber = null;
      _lastTappedAyahNumber = null;
      HapticFeedback.mediumImpact();
      final item = await _getAyahItem(surahNumber, ayahNumber);
      _shareAyahItem(item);
    });
  }

  void _onAyahTouchCancel() {
    _longPressTimer?.cancel();
    _longPressTriggered = false;
  }

  void _onAyahTouchUp(
    int surahNumber,
    int ayahNumber,
    AppPalette palette,
    bool isAr,
    String fontFamily,
  ) {
    _longPressTimer?.cancel();

    if (_longPressTriggered) {
      _longPressTriggered = false;
      return;
    }

    final now = DateTime.now();
    final isDoubleTap = (_lastTappedSurahNumber == surahNumber &&
            _lastTappedAyahNumber == ayahNumber) &&
        (now.difference(_lastTapTime).inMilliseconds < 270);

    if (isDoubleTap) {
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _lastTappedSurahNumber = null;
      _lastTappedAyahNumber = null;
      HapticFeedback.mediumImpact();
      _getAyahItem(surahNumber, ayahNumber).then((item) {
        _openAyahAttachmentsSheet(item, palette, isAr, fontFamily);
      });
    } else {
      _lastTappedSurahNumber = surahNumber;
      _lastTappedAyahNumber = ayahNumber;
      _lastTapTime = now;
      _singleTapTimer?.cancel();

      _singleTapTimer = Timer(const Duration(milliseconds: 270), () {
        if (_lastTappedSurahNumber == surahNumber && _lastTappedAyahNumber == ayahNumber) {
          _lastTappedSurahNumber = null;
          _lastTappedAyahNumber = null;
          HapticFeedback.selectionClick();
          _reciteAyahNumber(surahNumber, ayahNumber);
        }
      });
    }
  }

  Future<void> _playEntireSurah() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playFullSurah(
      surahNumber: _currentSurahNumber,
      totalVerses: _currentSurahMeta.versesCount,
      riwayahId: riwayahId,
    );
  }

  Future<void> _playEntireJuz() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    final juzAyat = await QuranDbService.instance.getAyahsByJuz(_currentJuzNumber);
    if (juzAyat.isEmpty) return;

    final queue = juzAyat.map((a) => AyahQueueTarget(
      surahNumber: a.surahNumber,
      ayahNumber: a.ayahNumber,
    )).toList();

    await QuranAudioService.instance.playAyahQueue(
      queue: queue,
      riwayahId: riwayahId,
    );
  }

  Future<void> _playEntirePage() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    final pageAyat = await QuranDbService.instance.getAyahsByPage(_currentPageNumber);
    if (pageAyat.isEmpty) return;

    final queue = pageAyat.map((a) => AyahQueueTarget(
      surahNumber: a.surahNumber,
      ayahNumber: a.ayahNumber,
    )).toList();

    await QuranAudioService.instance.playAyahQueue(
      queue: queue,
      riwayahId: riwayahId,
    );
  }

  void _openInlineRangeMode() {
    HapticFeedback.selectionClick();
    _rangeFromAyah = QuranAudioService.instance.rangeFromAyah ?? 1;
    _rangeToAyah = QuranAudioService.instance.rangeToAyah ?? _currentSurahMeta.versesCount;
    _rangeVerseRepeat = QuranAudioService.instance.verseRepeatCount;
    _rangeRangeRepeat = QuranAudioService.instance.rangeRepeatCount;
    _rangeFromController.text = _rangeFromAyah.toString();
    _rangeToController.text = _rangeToAyah.toString();

    setState(() {
      _isSpeedScrubberActive = false;
      _isRangeActive = true;
    });
  }

  Future<void> _confirmAndPlayRange() async {
    HapticFeedback.selectionClick();
    _sanitizeRangeFields();

    final minAyah = math.min(_rangeFromAyah, _rangeToAyah);
    final maxAyah = math.max(_rangeFromAyah, _rangeToAyah);

    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playRange(
      surahNumber: _currentSurahNumber,
      fromAyah: minAyah,
      toAyah: maxAyah,
      riwayahId: riwayahId,
      verseRepeatCount: _rangeVerseRepeat,
      rangeRepeatCount: _rangeRangeRepeat,
    );

    if (mounted) {
      setState(() {
        _isRangeActive = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final paletteId = settings.currentPaletteId;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final activeRiwayah = QuranDbService.instance.activeRiwayah;
    final activeFontFamily = activeRiwayah.fontFamily;
    final isHorizontal = settings.isHorizontalMushaf;
    final platformTextScaler = AppTextScalerScope.platformOf(context);

    // المزامنة اللحظية الفورية عند التبديل بين الوضعين الأفقي والعامودي
    if (_lastKnownIsHorizontal != null && _lastKnownIsHorizontal != isHorizontal) {
      if (!isHorizontal) {
        // تم التحويل إلى الوضع العامودي: قفز مباشر لسورة القراءة الحالية وجدولة التمرير
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_verticalSurahsPageController.hasClients) {
            _verticalSurahsPageController.jumpToPage(_currentSurahNumber - 1);
          }
          _resolveFirstAyahOfPageAndSetTarget(_currentSurahNumber, _currentPageNumber);
        });
      } else {
        // Give the visible page priority, then continue the remaining pack in background.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_horizontalPageController.hasClients) {
            _horizontalPageController.jumpToPage((_currentPageNumber - 1).clamp(0, widget.dynamicIndex.totalPages - 1));
          }
          QuranLayoutService.instance.prioritizePageForHorizontal(
            riwayahId: activeRiwayah.id,
            pageNumber: _currentPageNumber,
          );
        });
      }
    }
    _lastKnownIsHorizontal = isHorizontal;

    const TextStyle headerStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: AppColors.textSecondary,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10.0),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.borderLight, width: 0.6)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      isAr ? Icons.arrow_back : Icons.arrow_forward,
                      size: 19,
                      color: AppColors.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    splashRadius: 18,
                    tooltip: isAr ? 'خروج' : 'Back',
                    onPressed: () async {
                      await _clearReadingSessionOnExit();
                      QuranAudioService.instance.stop();
                      if (context.mounted) Navigator.pop(context);
                    },
                  ),
                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _playEntireJuz,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) {
                          final juzStr = NumberFormatterService.format(
                            _currentJuzNumber.toString(),
                            isArabicDigits: isArabicDigits,
                          );
                          return Text(
                            '${isAr ? "الجزء" : "Juz"} $juzStr',
                            style: headerStyle,
                          );
                        },
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _playEntirePage,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) => Text(
                          NumberFormatterService.format(
                            _currentPageNumber.toString(),
                            isArabicDigits: isArabicDigits,
                          ),
                          style: headerStyle,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _playEntireSurah,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) => Text(
                          _currentSurahMeta.nameAr,
                          style: headerStyle,
                        ),
                      ),
                    ),
                  ),

                  const Spacer(),
                  if (isHorizontal) ...[
                    _buildLayoutDownloadControl(
                      riwayahId: activeRiwayah.id,
                      pageNumber: _currentPageNumber,
                      palette: palette,
                      isAr: isAr,
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    icon: const Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: isAr ? 'الإعدادات' : 'Settings',
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MushafSettingsScreen(
                            currentSurahNumber: _currentSurahNumber,
                            currentSurahName: _currentSurahMeta.nameAr,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: platformTextScaler,
                      ),
                      child: isHorizontal
                          ? _buildHorizontalMushafPageView(
                              paletteId: paletteId,
                              palette: palette,
                              isAr: isAr,
                              fontFamily: activeFontFamily,
                              riwayahId: activeRiwayah.id,
                              isBold: settings.isQuranBold,
                            )
                          : _buildHorizontalSurahsPageViewForVerticalMode(
                              paletteId: paletteId,
                              palette: palette,
                              activeFontFamily: activeFontFamily,
                              quranFontSize: settings.quranFontSize,
                              isAr: isAr,
                              isBold: settings.isQuranBold,
                            ),
                    ),
                  ),

                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: 12,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: QuranAudioService.instance.isPlayingNotifier,
                      builder: (context, isPlaying, _) {
                        return ValueListenableBuilder<int?>(
                          valueListenable: QuranAudioService.instance.activeAyahNotifier,
                          builder: (context, activeAyah, _) {
                            final bool showAudioBar = isPlaying ||
                                activeAyah != null ||
                                _isRangeActive ||
                                _isCapsuleManuallyShown;

                            return AnimatedSlide(
                              offset: showAudioBar ? Offset.zero : const Offset(0, 1.4),
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                              child: AnimatedOpacity(
                                opacity: showAudioBar ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 220),
                                child: IgnorePointer(
                                  ignoring: !showAudioBar,
                                  child: _buildFloatingAudioCapsule(
                                    context,
                                    palette,
                                    isAr,
                                    isArabicDigits,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLayoutDownloadControl({
    required String riwayahId,
    required int pageNumber,
    required AppPalette palette,
    required bool isAr,
  }) {
    return ValueListenableBuilder<QuranLayoutDownloadProgress>(
      valueListenable: QuranLayoutService.instance.progressFor(riwayahId),
      builder: (context, progress, _) {
        final downloading =
            progress.status == QuranLayoutDownloadStatus.downloading;
        final paused = progress.status == QuranLayoutDownloadStatus.paused;
        final failed = progress.status == QuranLayoutDownloadStatus.failed;
        final complete = progress.status == QuranLayoutDownloadStatus.complete;
        final icon = downloading
            ? Icons.close_rounded
            : complete
                ? Icons.check_rounded
                : paused || failed
                    ? Icons.play_arrow_rounded
                    : Icons.cloud_download_outlined;
        final tooltip = downloading
            ? (isAr ? 'إيقاف تنزيل التخطيطات مؤقتاً' : 'Pause layout download')
            : paused
                ? (isAr ? 'استئناف تنزيل التخطيطات' : 'Resume layout download')
                : failed
                    ? (isAr ? 'إعادة المحاولة' : 'Retry layouts')
                    : complete
                        ? (isAr ? 'اكتمل تنزيل التخطيطات' : 'Layouts downloaded')
                        : (isAr ? 'تنزيل تخطيطات الصفحات' : 'Download page layouts');

        return SizedBox(
          width: 38,
          height: 38,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!complete)
                SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    value: progress.status == QuranLayoutDownloadStatus.idle
                        ? 0
                        : progress.fraction,
                    strokeWidth: 2.4,
                    color: palette.primary,
                    backgroundColor: AppColors.borderLight,
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                tooltip: tooltip,
                icon: Icon(icon, size: 18, color: palette.primary),
                onPressed: downloading
                    ? () => QuranLayoutService.instance
                        .pauseRiwayahLayoutsDownload(riwayahId)
                    : complete
                        ? null
                        : () => unawaited(
                              QuranLayoutService.instance
                                  .resumeRiwayahLayoutsDownload(
                                riwayahId,
                                priorityPage: pageNumber,
                              )
                                  .catchError((error) {
                                debugPrint('Layout retry failed: $error');
                                return const QuranLayoutDownloadResult(
                                  processedPages: 0,
                                  availablePages: 0,
                                  failedPages: [],
                                  cancelled: false,
                                );
                              }),
                            ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeaderDivider() {
    return Container(
      width: 1.2,
      height: 12,
      color: AppColors.borderLight,
    );
  }

  Widget _buildHorizontalMushafPageView({
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required String riwayahId,
    required bool isBold,
  }) {
    final Map<int, String> surahNamesMap = {
      for (final s in widget.dynamicIndex.surahs) s.number: s.nameAr
    };

    return PageView.builder(
      controller: _horizontalPageController,
      physics: SnappyMushafScrollPhysics(
        anchorIndex: _currentPageNumber - 1,
      ),
      itemCount: widget.dynamicIndex.totalPages,
      onPageChanged: (pageIndex) {
        final pageNum = pageIndex + 1;
        final surahFound = widget.dynamicIndex.getSurahForPage(pageNum);

        setState(() {
          _currentPageNumber = pageNum;
          if (surahFound != null) {
            _currentSurahNumber = surahFound.number;
            _currentSurahMeta = surahFound;
          }
          _currentJuzNumber = _calculateJuzForPage(pageNum);
        });

        // مزامنة متحكم السور العامودي في الخلفية دائماً
        if (_verticalSurahsPageController.hasClients) {
          _verticalSurahsPageController.jumpToPage(_currentSurahNumber - 1);
        }

        _saveReadingSession();
        _triggerPrefetchForSurroundings(pageNum);
      },
      itemBuilder: (context, pageIndex) {
        final pageNum = pageIndex + 1;
        final cacheKey = '${riwayahId}_$pageNum';

        final inMemoryItems = _horizontalCanvasCache[cacheKey];
        if (inMemoryItems != null && inMemoryItems.isNotEmpty) {
          return RepaintBoundary(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              child: _buildCanvasPageContent(
                items: inMemoryItems,
                pageNum: pageNum,
                paletteId: paletteId,
                palette: palette,
                isAr: isAr,
                fontFamily: fontFamily,
                isBold: isBold,
                surahNamesMap: surahNamesMap,
              ),
            ),
          );
        }

        return RepaintBoundary(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            child: FutureBuilder<List<QuranPageCanvasItem>>(
              future: _getHorizontalCanvasItems(
                pageNumber: pageNum,
                riwayahId: riwayahId,
                surahNamesMap: surahNamesMap,
              ),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !_horizontalCanvasCache.containsKey(cacheKey)) {
                  return Center(
                    child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
                  );
                }

                final items = snapshot.data ?? [];

                if (items.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isAr
                                ? 'تخطيط المصحف الأفقي غير متوفر حالياً لهذه الرواية'
                                : 'Horizontal layout is currently not available for this Riwayah',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                              height: 1.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              await QuranLayoutService.instance.prioritizePageForHorizontal(
                                riwayahId: riwayahId,
                                pageNumber: pageNum,
                              );
                              if (!mounted) return;
                              setState(() {
                                _horizontalCanvasCache.remove(cacheKey);
                                _horizontalCanvasInFlight.remove(cacheKey);
                              });
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                              child: Text(
                                isAr ? 'إعادة محاولة تخطيط هذه الصفحة' : 'Retry this page layout',
                                style: TextStyle(
                                  fontSize: 13.0,
                                  fontWeight: FontWeight.w600,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              context.read<SettingsProvider>().setMushafDisplayMode('vertical');
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                              child: Text(
                                isAr ? 'الانتقال إلى العرض العامودي' : 'Switch to Vertical Mode',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return _buildCanvasPageContent(
                  items: items,
                  pageNum: pageNum,
                  paletteId: paletteId,
                  palette: palette,
                  isAr: isAr,
                  fontFamily: fontFamily,
                  isBold: isBold,
                  surahNamesMap: surahNamesMap,
                );
              },
            ),
          ),
        );
      },
    );
  }

  double _calculateHorizontalPageFontSize({
    required List<QuranPageCanvasItem> items,
    required String fontFamily,
    required TextScaler textScaler,
  }) {
    final defaultTextStyle = DefaultTextStyle.of(context).style;

    double tokenWidth(QuranDisplayToken token) {
      final isMarker = token.isAyahMarker;
      final text = isMarker
          ? NumberFormatterService.format(token.text, isArabicDigits: true)
          : token.text;
      final fontSize = isMarker
          ? _kHorizontalQuranFontSize * _kHorizontalAyahMarkerScale
          : _kHorizontalQuranFontSize;
      // تُقاس الكلمات بوزن عريض احتياطاً لأن الآية النشطة قد تصبح عريضة أثناء التلاوة.
      final weight = isMarker
          ? (defaultTextStyle.fontWeight ?? FontWeight.normal)
          : FontWeight.bold;
      final cacheKey = <Object>[
        fontFamily,
        text,
        fontSize,
        textScaler.scale(fontSize),
        weight.value,
        defaultTextStyle.hashCode,
        isMarker,
      ].join('\u0000');

      if (!_horizontalTokenWidthCache.containsKey(cacheKey) &&
          _horizontalTokenWidthCache.length >= 4096) {
        _horizontalTokenWidthCache.remove(_horizontalTokenWidthCache.keys.first);
      }

      return _horizontalTokenWidthCache.putIfAbsent(cacheKey, () {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: defaultTextStyle.merge(
              TextStyle(
                fontFamily: fontFamily,
                fontSize: fontSize,
                fontWeight: weight,
                height: 1.0,
              ),
            ),
          ),
          textDirection: TextDirection.rtl,
          textScaler: textScaler,
        )..layout();
        final width = painter.width + (isMarker ? 3.0 : 1.0);
        painter.dispose();
        return width;
      });
    }

    var pageFontSize = _kHorizontalQuranFontSize;
    for (final item in items) {
      if (!item.isLine || item.lineLayout == null) continue;

      var lineWidth = 0.0;
      for (final token in item.lineLayout!.tokens) {
        lineWidth += tokenWidth(token);
      }
      if (lineWidth <= _kHorizontalSafeLineWidth || lineWidth <= 0) continue;

      final requiredFontSize =
          _kHorizontalQuranFontSize * _kHorizontalSafeLineWidth / lineWidth;
      pageFontSize = math.min(pageFontSize, requiredFontSize).toDouble();
    }

    if (pageFontSize >= _kHorizontalQuranFontSize) {
      return _kHorizontalQuranFontSize;
    }

    // التقريب إلى الأسفل لأقرب جزء من مئة يترك هامشاً يمنع تجاوز الحافة.
    return (pageFontSize * 100).floorToDouble() / 100.0;
  }

  int _countLineWords(QuranLineLayout line) =>
      line.tokens.where((token) => token.isWord).length;

  Widget _buildCanvasPageContent({
    required List<QuranPageCanvasItem> items,
    required int pageNum,
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required bool isBold,
    required Map<int, String> surahNamesMap,
  }) {
    return ValueListenableBuilder<int?>(
      valueListenable: QuranAudioService.instance.activeSurahNotifier,
      builder: (context, activeSurah, _) {
        return ValueListenableBuilder<int?>(
          valueListenable: QuranAudioService.instance.activeAyahNotifier,
          builder: (context, activeAyah, _) {
            final pageFontSize = _calculateHorizontalPageFontSize(
              items: items,
              fontFamily: fontFamily,
              textScaler: MediaQuery.textScalerOf(context),
            );

            final Map<int, List<int>> surahVerseLineIndices = {};
            for (int i = 0; i < items.length; i++) {
              if (items[i].isLine) {
                surahVerseLineIndices.putIfAbsent(items[i].surahNumber, () => []).add(i);
              }
            }

            // الاستثناء يبدأ من آخر السور فقط، ولا يعتمد على عدد كلمات السطر الحالي وحده.
            final Map<int, bool> shortSurahFinalLineIsExempt = {};
            for (final entry in surahVerseLineIndices.entries) {
              final surahNumber = entry.key;
              final lineIndices = entry.value;
              if (surahNumber < _kFirstShortSurahNumber ||
                  lineIndices.isEmpty) {
                continue;
              }

              final meta = widget.dynamicIndex.surahs
                  .where((surah) => surah.number == surahNumber)
                  .firstOrNull;
              if (meta == null || pageNum != meta.endPage) continue;

              final finalLine = items[lineIndices.last].lineLayout;
              shortSurahFinalLineIsExempt[surahNumber] =
                  finalLine != null && _countLineWords(finalLine) <= 7;
            }

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleMarginTap,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  child: Container(
                    width: 345.0,
                    height: 550.0,
                    padding: const EdgeInsets.symmetric(horizontal: 9.0, vertical: 4.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: List.generate(items.length, (index) {
                        final item = items[index];

                        switch (item.type) {
                          case CanvasItemType.surahHeader:
                            final surahName = surahNamesMap[item.surahNumber] ?? '';
                            return _buildSurahHeaderBanner(
                              surahNumber: item.surahNumber,
                              surahName: surahName,
                              fontFamily: fontFamily,
                              palette: palette,
                            );

                          case CanvasItemType.basmalah:
                            return _buildBasmalahBanner(
                              fontFamily: fontFamily,
                              isBold: isBold,
                              fontSize: pageFontSize,
                            );

                          case CanvasItemType.verseLine:
                            final lineList = surahVerseLineIndices[item.surahNumber] ?? [];
                            final int posInSurah = lineList.indexOf(index);
                            final bool isLastLineInSurah =
                                lineList.isNotEmpty && posInSurah == lineList.length - 1;
                            final bool isPenultimateLineInSurah =
                                lineList.length >= 2 && posInSurah == lineList.length - 2;
                            final bool finalLineIsExempt =
                                shortSurahFinalLineIsExempt[item.surahNumber] ?? false;
                            final bool isShortSurahEnding = finalLineIsExempt &&
                                (isLastLineInSurah ||
                                    (isPenultimateLineInSurah &&
                                        _countLineWords(item.lineLayout!) <= 7));

                            return SizedBox(
                              width: _kMushafLineWidth,
                              height: _kMushafLineHeight,
                              child: _buildHorizontalSingleLine(
                                line: item.lineLayout!,
                                activeSurah: activeSurah,
                                activeAyah: activeAyah,
                                paletteId: paletteId,
                                palette: palette,
                                isAr: isAr,
                                fontFamily: fontFamily,
                                pageNumber: pageNum,
                                pageFontSize: pageFontSize,
                                isShortSurahEnding: isShortSurahEnding,
                                isBold: isBold,
                              ),
                            );
                        }
                      }),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSurahHeaderBanner({
    required int surahNumber,
    required String surahName,
    required String fontFamily,
    required AppPalette palette,
  }) {
    return Container(
      width: _kMushafLineWidth,
      height: 34.0,
      margin: const EdgeInsets.symmetric(vertical: 2.0),
      alignment: Alignment.center,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          final riwayahId = QuranDbService.instance.activeRiwayah.id;
          final meta = widget.dynamicIndex.surahs
              .where((s) => s.number == surahNumber)
              .firstOrNull;
          if (meta != null) {
            QuranAudioService.instance.playFullSurah(
              surahNumber: surahNumber,
              totalVerses: meta.versesCount,
              riwayahId: riwayahId,
            );
          }
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '«',
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.primary.withValues(alpha: 0.45),
                height: 1.0,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              surahName,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.dark,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '»',
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.primary.withValues(alpha: 0.45),
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasmalahBanner({
    required String fontFamily,
    required bool isBold,
    required double fontSize,
  }) {
    return SizedBox(
      width: _kMushafLineWidth,
      height: 26.0,
      child: Center(
        child: Text(
          'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
          textDirection: TextDirection.rtl,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            height: 1.0,
            color: AppColors.textPrimary,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalSingleLine({
    required QuranLineLayout line,
    required int? activeSurah,
    required int? activeAyah,
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required int pageNumber,
    required double pageFontSize,
    required bool isShortSurahEnding,
    required bool isBold,
  }) {
    final List<Widget> widgets = [];
    final tokens = line.tokens;

    final bool isFirstTwoPages = (pageNumber == 1 || pageNumber == 2);
    final bool isExemptFromJustification = isFirstTwoPages || isShortSurahEnding;
    final double markerFontSize = pageFontSize * _kHorizontalAyahMarkerScale;

    for (final token in tokens) {
      final isAyahPlaying = (activeSurah == token.surahNumber && activeAyah == token.ayahNumber);
      final key = '${token.surahNumber}_${token.ayahNumber}';
      final bookmarks = _activeBookmarks[key] ?? {};

      if (token.isAyahMarker) {
        final ayahNumStr = NumberFormatterService.format(token.text, isArabicDigits: true);
        widgets.add(
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showBookmarkOptionsSheet(
              surahNumber: token.surahNumber,
              ayahNumber: token.ayahNumber,
              isAr: isAr,
              paletteId: paletteId,
              palette: palette,
            ),
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Text(
                    ayahNumStr,
                    textDirection: TextDirection.rtl,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: markerFontSize,
                      height: 1.0,
                      color: isAyahPlaying ? palette.primary : const Color(0xFF64748B),
                    ),
                  ),
                ),
                if (bookmarks.isNotEmpty)
                  Positioned(
                    top: -5.0,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: bookmarks.map((type) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 0.5),
                          child: SizedBox(
                            width: 4.0,
                            height: 7.5,
                            child: CustomPaint(
                              painter: _BookmarkRibbonPainter(
                                color: BookmarkColorResolver.getColor(type, paletteId, palette),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        );
      } else {
        widgets.add(
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _onAyahTouchDown(token.surahNumber, token.ayahNumber),
            onTapCancel: _onAyahTouchCancel,
            onTapUp: (_) => _onAyahTouchUp(token.surahNumber, token.ayahNumber, palette, isAr, fontFamily),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 0.5),
              decoration: BoxDecoration(
                color: isAyahPlaying ? palette.primary.withValues(alpha: 0.16) : Colors.transparent,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                token.text,
                textDirection: TextDirection.rtl,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: pageFontSize,
                  height: 1.0,
                  color: isAyahPlaying
                      ? palette.dark
                      : (activeAyah != null ? const Color(0xFF1E293B).withValues(alpha: 0.35) : const Color(0xFF1E293B)),
                  fontWeight: isAyahPlaying
                      ? FontWeight.bold
                      : (isBold ? FontWeight.bold : FontWeight.normal),
                ),
              ),
            ),
          ),
        );
      }
    }

    if (isExemptFromJustification) {
      return SizedBox(
        width: _kMushafLineWidth,
        height: _kMushafLineHeight,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            textDirection: TextDirection.rtl,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: widgets,
          ),
        ),
      );
    }

    return SizedBox(
      width: _kMushafLineWidth,
      height: _kMushafLineHeight,
      child: Row(
        mainAxisSize: MainAxisSize.max,
        textDirection: TextDirection.rtl,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: widgets,
      ),
    );
  }

  Widget _buildHorizontalSurahsPageViewForVerticalMode({
    required int paletteId,
    required AppPalette palette,
    required String activeFontFamily,
    required double quranFontSize,
    required bool isAr,
    required bool isBold,
  }) {
    return PageView.builder(
      controller: _verticalSurahsPageController,
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      itemCount: widget.dynamicIndex.surahs.length,
      onPageChanged: (index) {
        final newSurahNumber = index + 1;
        final newMeta = widget.dynamicIndex.surahs[index];

        int targetPage = newMeta.startPage;
        final existingController = _surahScrollControllers[newSurahNumber];
        if (existingController != null && existingController.hasClients) {
          final cachedAyahs = _surahsAyatCache[newSurahNumber];
          if (cachedAyahs != null && cachedAyahs.isNotEmpty) {
            final maxScroll = existingController.position.maxScrollExtent;
            if (maxScroll > 0) {
              final ratio = (existingController.offset / maxScroll).clamp(0.0, 1.0);
              final ayahIdx = (ratio * (cachedAyahs.length - 1)).round();
              targetPage = cachedAyahs[ayahIdx].pageNumber;
            }
          }
        }

        // لا نعيد بناء الشاشة كلها عند تقليب سورة؛ نص السورة قد يحوي مئات الآيات.
        // نحدّث البيانات أولاً ثم نعيد بناء مؤشرات الشريط العلوي وحدها.
        _currentSurahNumber = newSurahNumber;
        _currentSurahMeta = newMeta;
        _currentPageNumber = targetPage;
        _currentJuzNumber = _calculateJuzForPage(targetPage);
        _readingPositionRevision.value++;

        // مزامنة متحكم الصفحات الأفقي بالتبعية دائماً
        if (_horizontalPageController.hasClients) {
          _horizontalPageController.jumpToPage(targetPage - 1);
        }

        _saveReadingSession();
      },
      itemBuilder: (context, index) {
        final surahNumber = index + 1;
        final surahMeta = widget.dynamicIndex.surahs[index];

        return RepaintBoundary(
          child: FutureBuilder<List<AyahItem>>(
            future: _getSurahAyahsFuture(surahNumber),
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return Center(
                  child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
                );
              }

              final ayahs = snapshot.data!;

              // توجيه فوري نحو الآية المستهدفة بمجرد اكتمال بناء عناصر السورة
              if (surahNumber == _currentSurahNumber && _pendingScrollTargetAyah != null) {
                _scrollToTargetAyahInVerticalMode(_pendingScrollTargetAyah!);
              }

              final scrollController = _surahScrollControllers.putIfAbsent(
                surahNumber,
                () {
                  final controller = ScrollController();
                  controller.addListener(() {
                    if (!controller.hasClients) return;
                    final maxScroll = controller.position.maxScrollExtent;
                    if (maxScroll <= 0) return;

                    // تعطيل تحديث الصفحة المؤقت أثناء حركة التمرير البرمجي المستهدفة
                    if (_pendingScrollTargetAyah != null) return;

                    final offset = controller.offset.clamp(0.0, maxScroll);
                    final ratio = offset / maxScroll;

                    final ayahIndex = (ratio * (ayahs.length - 1)).round().clamp(0, ayahs.length - 1);
                    final computedPage = ayahs[ayahIndex].pageNumber;

                    if (computedPage != _currentPageNumber) {
                      _currentPageNumber = computedPage;
                      _currentJuzNumber = _calculateJuzForPage(computedPage);
                      // تحديث أرقام الصفحة والجزء فقط، دون إعادة بناء النص الطويل للسورة.
                      _readingPositionRevision.value++;

                      if (_horizontalPageController.hasClients) {
                        _horizontalPageController.jumpToPage(computedPage - 1);
                      }

                      _saveReadingSession();
                    }
                  });
                  return controller;
                },
              );

              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _handleMarginTap,
                child: SingleChildScrollView(
                  controller: scrollController,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 88.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 4),
                      Center(
                        child: InkWell(
                          onTap: _playEntireSurah,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(
                                  '«',
                                  style: TextStyle(
                                    fontFamily: activeFontFamily,
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.primary.withValues(alpha: 0.45),
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  surahMeta.nameAr,
                                  style: TextStyle(
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.dark,
                                    fontFamily: activeFontFamily,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '»',
                                  style: TextStyle(
                                    fontFamily: activeFontFamily,
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.primary.withValues(alpha: 0.45),
                                    height: 1.0,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (surahNumber != 9) ...[
                        Center(
                          child: Text(
                            'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontFamily: activeFontFamily,
                              fontSize: quranFontSize * 0.88,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      _buildJustifiedAyahsFlow(
                        ayahs: ayahs,
                        paletteId: paletteId,
                        palette: palette,
                        fontFamily: activeFontFamily,
                        fontSize: quranFontSize,
                        isAr: isAr,
                        isBold: isBold,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildJustifiedAyahsFlow({
    required List<AyahItem> ayahs,
    required int paletteId,
    required AppPalette palette,
    required String fontFamily,
    required double fontSize,
    required bool isAr,
    required bool isBold,
  }) {
    final double markerFontSize = fontSize * 1.16;

    return ValueListenableBuilder<int?>(
      valueListenable: QuranAudioService.instance.activeAyahNotifier,
      builder: (context, audioAyah, _) {
        final spans = <InlineSpan>[];

        for (final ayah in ayahs) {
          final cleanText = ayah.text.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();

          final isAudioPlaying = audioAyah != null &&
              QuranAudioService.instance.currentSurah == ayah.surahNumber &&
              audioAyah == ayah.ayahNumber;

          // مفتاح مركب فريد يربط رقم السورة والآية معاً لضمان دقة التمرير والعلامات
          final keyStr = '${ayah.surahNumber}_${ayah.ayahNumber}';
          final bookmarks = _activeBookmarks[keyStr] ?? {};
          final anchorKey = _ayahKeys.putIfAbsent(keyStr, () => GlobalKey());

          final textRecognizer = _textRecognizers.putIfAbsent(
            keyStr,
            () {
              final r = TapGestureRecognizer();
              r.onTapDown = (_) {
                _onAyahTouchDown(ayah.surahNumber, ayah.ayahNumber);
              };
              r.onTapCancel = _onAyahTouchCancel;
              r.onTapUp = (_) {
                _onAyahTouchUp(ayah.surahNumber, ayah.ayahNumber, palette, isAr, fontFamily);
              };
              return r;
            },
          );

          spans.add(
            WidgetSpan(
              child: SizedBox(
                key: anchorKey,
                width: 0,
                height: 0,
              ),
            ),
          );

          spans.add(
            TextSpan(
              text: cleanText,
              recognizer: textRecognizer,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: fontSize,
                height: 1.80,
                color: isAudioPlaying
                    ? const Color(0xFF0F172A)
                    : (audioAyah != null
                        ? const Color(0xFF1E293B).withValues(alpha: 0.35)
                        : const Color(0xFF1E293B)),
                fontWeight: isAudioPlaying
                    ? FontWeight.bold
                    : (isBold ? FontWeight.bold : FontWeight.normal),
              ),
            ),
          );

          // Hair spaces keep the marker close to its ayah without letting
          // WidgetSpan's bidi placeholder reorder neighbouring verse numbers.
          spans.add(const TextSpan(text: '\u200A'));

          final ayahNumStr = NumberFormatterService.format(
            ayah.ayahNumber.toString(),
            isArabicDigits: true,
          );
          final markerRecognizer = _markerRecognizers.putIfAbsent(
            keyStr,
            () => TapGestureRecognizer(),
          )..onTap = () => _showBookmarkOptionsSheet(
                surahNumber: ayah.surahNumber,
                ayahNumber: ayah.ayahNumber,
                isAr: isAr,
                paletteId: paletteId,
                palette: palette,
              );

          spans.add(
            TextSpan(
              text: ayahNumStr,
              recognizer: markerRecognizer,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: markerFontSize,
                height: 1.0,
                color: isAudioPlaying ? palette.primary : const Color(0xFF64748B),
              ),
            ),
          );

          // Keep bookmark state visible without introducing another inline
          // widget placeholder into the right-to-left verse-number sequence.
          for (final type in bookmarks) {
            spans.add(
              TextSpan(
                text: '•',
                style: TextStyle(
                  fontFamily: 'PlaypenSansArabic',
                  fontSize: 5.5,
                  height: 1.0,
                  color: BookmarkColorResolver.getColor(type, paletteId, palette),
                ),
              ),
            );
          }

          spans.add(const TextSpan(text: '\u200A'));
        }

        return Text.rich(
          TextSpan(children: spans),
          textAlign: TextAlign.justify,
          textDirection: TextDirection.rtl,
        );
      },
    );
  }

  Widget _buildFloatingAudioCapsule(
    BuildContext context,
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    final double capsuleHeight = _isRangeActive ? 68.0 : 48.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      height: capsuleHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette.cardGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(_isRangeActive ? 18 : 24),
        boxShadow: [
          BoxShadow(
            color: palette.primary.withValues(alpha: 0.32),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_isRangeActive ? 18 : 24),
        child: _isRangeActive
            ? _buildRangeCapsuleContent(palette, isAr, isArabicDigits)
            : (_isSpeedScrubberActive
                ? _buildSpeedScrubberContent(palette, isArabicDigits)
                : _buildStandardAudioBarContent(palette, isAr, isArabicDigits)),
      ),
    );
  }

  Widget _buildStandardAudioBarContent(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: QuranAudioService.instance.playbackRateNotifier,
              builder: (context, rate, _) {
                final String speedLabel =
                    '${NumberFormatterService.format(rate.toStringAsFixed(1), isArabicDigits: isArabicDigits)}x';

                return InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() {
                      _isSpeedScrubberActive = true;
                    });
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      speedLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'PlaypenSansArabic',
                      ),
                    ),
                  ),
                );
              },
            ),

            Row(
              textDirection: TextDirection.ltr,
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, size: 24, color: Colors.white),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  constraints: const BoxConstraints(),
                  splashRadius: 18,
                  tooltip: isAr ? 'الآية التالية' : 'Next verse',
                  onPressed: () async {
                    HapticFeedback.selectionClick();
                    await QuranAudioService.instance.playNextAyah(
                      maxVersesInSurah: _currentSurahMeta.versesCount,
                    );
                  },
                ),
                const SizedBox(width: 4),

                ValueListenableBuilder<bool>(
                  valueListenable: QuranAudioService.instance.isPlayingNotifier,
                  builder: (context, isPlaying, _) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: QuranAudioService.instance.isBufferingNotifier,
                      builder: (context, isBuffering, _) {
                        if (isBuffering) {
                          return const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            ),
                          );
                        }

                        return InkWell(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            if (isPlaying) {
                              QuranAudioService.instance.pause();
                            } else {
                              if (QuranAudioService.instance.currentAyah != null) {
                                QuranAudioService.instance.resume();
                              } else {
                                final riwayahId = QuranDbService.instance.activeRiwayah.id;
                                QuranAudioService.instance.playAyah(
                                  surahNumber: _currentSurahNumber,
                                  ayahNumber: 1,
                                  riwayahId: riwayahId,
                                );
                              }
                            }
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: Padding(
                            padding: const EdgeInsets.all(6.0),
                            child: Icon(
                              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              size: 28,
                              color: Colors.white,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(width: 4),

                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded, size: 24, color: Colors.white),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  constraints: const BoxConstraints(),
                  splashRadius: 18,
                  tooltip: isAr ? 'الآية السابقة' : 'Previous verse',
                  onPressed: () async {
                    HapticFeedback.selectionClick();
                    await QuranAudioService.instance.playPreviousAyah();
                  },
                ),
              ],
            ),

            IconButton(
              icon: const Icon(Icons.repeat_rounded, size: 21, color: Colors.white),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              splashRadius: 16,
              tooltip: isAr ? 'تحديد النطاق' : 'Range',
              onPressed: _openInlineRangeMode,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeedScrubberContent(AppPalette palette, bool isArabicDigits) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        height: 48,
        child: Row(
          textDirection: TextDirection.ltr,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildSpeedCircleButton(
              icon: Icons.replay_rounded,
              onTap: () {
                HapticFeedback.selectionClick();
                QuranAudioService.instance.setPlaybackRate(1.0);
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.remove_rounded,
              onTap: () {
                final current = QuranAudioService.instance.playbackRate;
                final next = double.parse((current - 0.1).clamp(0.25, 2.0).toStringAsFixed(1));
                if (next != current) {
                  HapticFeedback.selectionClick();
                  QuranAudioService.instance.setPlaybackRate(next);
                }
              },
            ),

            ValueListenableBuilder<double>(
              valueListenable: QuranAudioService.instance.playbackRateNotifier,
              builder: (context, rate, _) {
                final rateFormatted = NumberFormatterService.format(
                  rate.toStringAsFixed(1),
                  isArabicDigits: isArabicDigits,
                );

                return Container(
                  width: 66,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 5,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${rateFormatted}x',
                    style: TextStyle(
                      color: palette.dark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'PlaypenSansArabic',
                    ),
                  ),
                );
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.add_rounded,
              onTap: () {
                final current = QuranAudioService.instance.playbackRate;
                final next = double.parse((current + 0.1).clamp(0.25, 2.0).toStringAsFixed(1));
                if (next != current) {
                  HapticFeedback.selectionClick();
                  QuranAudioService.instance.setPlaybackRate(next);
                }
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.close_rounded,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _isSpeedScrubberActive = false;
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRangeCapsuleContent(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 6.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Text(
                isAr ? 'من' : 'From',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 5),
              _buildInlineAyahInputField(
                controller: _rangeFromController,
                focusNode: _rangeFromFocusNode,
                palette: palette,
              ),

              const SizedBox(width: 10),

              Text(
                isAr ? 'إلى' : 'To',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 5),
              _buildInlineAyahInputField(
                controller: _rangeToController,
                focusNode: _rangeToFocusNode,
                palette: palette,
              ),

              const Spacer(),

              InkWell(
                onTap: _confirmAndPlayRange,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: palette.primary,
                    size: 22,
                  ),
                ),
              ),

              const SizedBox(width: 8),

              InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    _isRangeActive = false;
                  });
                },
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),

          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildInlineStepper(
                label: isAr ? 'الآية' : 'Verse',
                count: _rangeVerseRepeat,
                isArabicDigits: isArabicDigits,
                onDecrement: () {
                  if (_rangeVerseRepeat > 1) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeVerseRepeat--);
                  }
                },
                onIncrement: () {
                  if (_rangeVerseRepeat < 20) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeVerseRepeat++);
                  }
                },
              ),

              _buildInlineStepper(
                label: isAr ? 'النطاق' : 'Range',
                count: _rangeRangeRepeat,
                isArabicDigits: isArabicDigits,
                onDecrement: () {
                  if (_rangeRangeRepeat > 1) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeRangeRepeat--);
                  }
                },
                onIncrement: () {
                  if (_rangeRangeRepeat < 20) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeRangeRepeat++);
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInlineAyahInputField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required AppPalette palette,
  }) {
    return Container(
      width: 44,
      height: 26,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: focusNode.hasFocus ? Colors.white : Colors.white.withValues(alpha: 0.35),
          width: 1.0,
        ),
      ),
      alignment: Alignment.center,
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
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
        decoration: const InputDecoration(
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
        ),
        onChanged: (val) {
          final parsed = int.tryParse(val.trim());
          if (parsed != null && parsed > _currentSurahMeta.versesCount) {
            controller.text = _currentSurahMeta.versesCount.toString();
            controller.selection = TextSelection.fromPosition(
              TextPosition(offset: controller.text.length),
            );
          }
        },
      ),
    );
  }

  Widget _buildInlineStepper({
    required String label,
    required int count,
    required bool isArabicDigits,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
  }) {
    final countStr = NumberFormatterService.format(
      count.toString(),
      isArabicDigits: isArabicDigits,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 12.0,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 6),
        InkWell(
          onTap: count > 1 ? onDecrement : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: count > 1 ? 0.22 : 0.10),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.remove_rounded,
              color: count > 1 ? Colors.white : Colors.white38,
              size: 15,
            ),
          ),
        ),
        Container(
          constraints: const BoxConstraints(minWidth: 24),
          alignment: Alignment.center,
          child: Text(
            countStr,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.0,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
            ),
          ),
        ),
        InkWell(
          onTap: count < 20 ? onIncrement : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: count < 20 ? 0.22 : 0.10),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.add_rounded,
              color: count < 20 ? Colors.white : Colors.white38,
              size: 15,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSpeedCircleButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.20),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}


